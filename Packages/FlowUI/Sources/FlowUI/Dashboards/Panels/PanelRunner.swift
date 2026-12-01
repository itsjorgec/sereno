// PanelRunner — runs a dashboard's panel queries, caches their results and keeps them fresh (ADR 0031 §6): a
// per-panel `refresh_seconds` timer while started, device-log flushes and finished runs coalesced to one refresh per
// 10 s window for the panels that read the log or the run views (D-119 note 2026-11-14, ADR 0031 §6 note
// 2026-11-15), and manual refreshes. One run per panel at a time; a
// refresh asked for during a run is remembered and runs once after it. Every run binds the dashboard's time range
// at that moment (D-119), so a preset such as "Last 24 h" moves with each refresh; changing the range re-runs every
// panel. A statement that groups by `:bucket_seconds` and comes back truncated climbs to coarser buckets inside the
// same deadline budget (`PanelBucketLadder`), and the rung that worked is remembered per panel (D-119 note
// 2026-11-14).
//
// Performance (dash-perf, 2026-11-14): each panel's state, running flag and result live in its own observable
// `PanelSlot`, so a card's body depends on its own panel only (one dictionary of states made every card re-run its
// body whenever any panel started or finished: 16 card bodies for one panel's refresh on an eight-panel dashboard).
// A result is shaped (`PanelData.make`, about 6 ms for a 1,000-row line in a debug build) off the main actor inside
// the run, so eight results landing together no longer queue their shaping on the main actor.

import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation

/// What a panel's card shows.
public enum PanelState: Sendable, Equatable {
    /// Not run yet.
    case idle
    /// The first run (or the run after a failure) is in flight; a refresh over loaded data keeps `.loaded`.
    case loading
    case loaded(PanelData, updatedAt: Date, isTruncated: Bool)
    /// The query was refused or failed; `offset` is SQLite's UTF-8 byte offset into the SQL, when it gave one.
    case failed(message: String, offset: Int?)
    /// Interrupted past ``Dashboard/panelDeadline``.
    case timedOut(Duration)
}

/// One panel's live state; the card observes only its own slot.
@MainActor
@Observable
final class PanelSlot {
    var state: PanelState = .idle
    /// A query is in flight (the card shows a small progress mark over loaded data).
    var isRunning = false
    /// The last successful result; `nil` before one or after a failure.
    var result: QueryResult?
    /// The kept result's bucket when coarser than the span's own (D-119 note 2026-11-14); the footer names it.
    var coarserBucket: Int?

    /// Back to the state of a panel never run (the panel left the dashboard).
    func reset() {
        state = .idle
        isRunning = false
        result = nil
        coarserBucket = nil
    }

    /// Writes only a change, so a refresh with the same bucket invalidates nothing more than the state.
    func setCoarserBucket(_ bucket: Int?) {
        if coarserBucket != bucket {
            coarserBucket = bucket
        }
    }
}

@MainActor
@Observable
public final class PanelRunner {
    /// Runs one panel with the values of its `:from`, `:to` and `:bucket_seconds` (bound only when named) and the
    /// deadline left in this refresh's budget (`Dashboard.panelDeadline` for the first query of a refresh).
    public typealias Query = @Sendable (Panel, PanelQueryParameters, Duration) async throws -> QueryResult

    /// Tables whose rows the device log writes: a panel reading any of them refreshes on a flush (ADR 0031 §6).
    public static let deviceLogTables: Set<String> = ["device_state_log", "devices_cache", "builtin_device_events"]
    /// Tables a finished run changes: a panel whose last result read any of them refreshes on
    /// ``DashboardRefreshSignal/flowRuns`` (ADR 0031 §6 note 2026-11-15). A run's start sends no signal.
    public static let flowRunTables: Set<String> = ["builtin_flow_runs", "builtin_flows", "runs", "flows"]
    /// The first device-log flush (or finished run) starts a window this long; the panels reading what the signals
    /// in it changed re-run once when it ends, and signals inside it are absorbed (`t.deviceLogRefresh`, D-119 note
    /// 2026-11-14).
    public static let signalCoalesceWindow: Duration = DesignTokens.Motion.dashboardDeviceLogRefresh

    /// Panels with a query in flight.
    public var runningPanels: Set<Panel.ID> {
        Set(slots.filter(\.value.isRunning).keys)
    }

    private enum SignalSource {
        case once(AsyncStream<DashboardRefreshSignal>?)
        case factory(@MainActor () -> AsyncStream<DashboardRefreshSignal>?)
    }

    @ObservationIgnored private let query: Query
    @ObservationIgnored private var signalSource: SignalSource
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let coalesceWindow: Duration
    @ObservationIgnored private var panels: [Panel.ID: Panel] = [:]
    @ObservationIgnored private var order: [Panel.ID] = []
    /// Created on first read and kept for the runner's life (a panel that leaves is reset, so a card still on
    /// screen for a frame never observes a slot nobody writes).
    @ObservationIgnored private var slots: [Panel.ID: PanelSlot] = [:]
    @ObservationIgnored private var timers: [Panel.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var runs: [Panel.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var rerun: Set<Panel.ID> = []
    /// The coarser rung that worked per panel (D-119 note 2026-11-14); forgotten when the range, the SQL or the
    /// options change.
    @ObservationIgnored private var rungs: [Panel.ID: Int] = [:]
    /// Bumped whenever a panel's rung is forgotten, so a run that started earlier cannot store a stale one.
    @ObservationIgnored private var rungEpochs: [Panel.ID: Int] = [:]
    @ObservationIgnored private var signalTask: Task<Void, Never>?
    @ObservationIgnored private var pendingSignalRefresh: Task<Void, Never>?
    /// The tables the signals of the pending window changed (``deviceLogTables``, ``flowRunTables`` or both).
    @ObservationIgnored private var pendingSignalTables: Set<String> = []
    @ObservationIgnored public private(set) var isStarted = false
    /// The open dashboard's range; ``setTimeRange(_:)`` changes it and re-runs the panels.
    @ObservationIgnored public private(set) var timeRange = DashboardTimeRange.defaultRange
    /// The open dashboard's home, bound as `:home` (`nil` = All homes, `NULL`; ADR 0041 §7).
    @ObservationIgnored public private(set) var home: HomeID?
    /// Refresh signals received; tests read it to know a burst was consumed.
    @ObservationIgnored private(set) var signalsReceived = 0

    /// `signals` is consumed by the first ``start(panels:)``; a runner restarted after ``stop()`` gets no further
    /// signals from it. Use ``init(query:makeSignals:clock:now:coalesceWindow:)`` for a runner that restarts.
    public convenience init(
        query: @escaping Query,
        signals: AsyncStream<DashboardRefreshSignal>?,
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping @MainActor () -> Date = { Date() },
        coalesceWindow: Duration = PanelRunner.signalCoalesceWindow
    ) {
        self.init(
            query: query, source: .once(signals), clock: clock, now: now, coalesceWindow: coalesceWindow
        )
    }

    /// `makeSignals` is called on every ``start(panels:)``, so a runner stopped while the section is hidden
    /// follows the device log again when it starts.
    public convenience init(
        query: @escaping Query,
        makeSignals: @escaping @MainActor () -> AsyncStream<DashboardRefreshSignal>?,
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping @MainActor () -> Date = { Date() },
        coalesceWindow: Duration = PanelRunner.signalCoalesceWindow
    ) {
        self.init(
            query: query, source: .factory(makeSignals), clock: clock, now: now, coalesceWindow: coalesceWindow
        )
    }

    /// Runs panels through ``runPanel(_:_:deadline:runtime:)`` and follows
    /// ``AppRuntime/dashboardRefreshSignals()``.
    public convenience init(runtime: AppRuntime) {
        self.init(
            query: { panel, parameters, deadline in
                try await PanelRunner.runPanel(panel, parameters, deadline: deadline, runtime: runtime)
            },
            makeSignals: { runtime.dashboardRefreshSignals() }
        )
    }

    private init(
        query: @escaping Query,
        source: SignalSource,
        clock: any Clock<Duration>,
        now: @escaping @MainActor () -> Date,
        coalesceWindow: Duration
    ) {
        self.query = query
        signalSource = source
        self.clock = clock
        self.now = now
        self.coalesceWindow = coalesceWindow
    }

    /// A panel query on the runtime's user tables: named parameters, the deadline (what is left of the panel
    /// deadline in this refresh), the row cap (ADR 0031 §3). The one panel query path (the editor preview uses it
    /// too). Throws ``AppRuntimeError/notRunning`` while the runtime is stopped.
    nonisolated static func runPanel(
        _ panel: Panel, _ parameters: PanelQueryParameters, deadline: Duration = Dashboard.panelDeadline,
        runtime: AppRuntime
    ) async throws -> QueryResult {
        guard let tables = await runtime.userTables else { throw AppRuntimeError.notRunning }
        return try await tables.query(sql: panel.sql, parameters: parameters, deadline: deadline)
    }

    // MARK: - Reading

    /// The panel's slot, created on first read.
    func slot(for panelID: Panel.ID) -> PanelSlot {
        if let slot = slots[panelID] {
            return slot
        }
        let slot = PanelSlot()
        slots[panelID] = slot
        return slot
    }

    public func state(for panelID: Panel.ID) -> PanelState {
        slot(for: panelID).state
    }

    public func isRunning(_ panelID: Panel.ID) -> Bool {
        slot(for: panelID).isRunning
    }

    /// The tables the panel's last successful run read; empty before one.
    public func tablesRead(for panelID: Panel.ID) -> Set<String> {
        slots[panelID]?.result?.tablesRead ?? []
    }

    /// The panel's last successful result; `nil` before one or after a failure. The card reads it beside
    /// ``state(for:)``, which changes with it, for the "No time range" marker (D-119).
    public func result(for panelID: Panel.ID) -> QueryResult? {
        slot(for: panelID).result
    }

    /// The bucket the panel's last result was grouped by, when coarser than the span's own; the footer shows
    /// "30-min buckets" (D-119 note 2026-11-14).
    public func coarserBucket(for panelID: Panel.ID) -> Int? {
        slot(for: panelID).coarserBucket
    }

    /// The rung the next refresh of the panel starts from, when it is not the span's own (tests).
    func rememberedBucket(for panelID: Panel.ID) -> Int? {
        rungs[panelID]
    }

    /// Previews only: shows `state` without running anything.
    func setPreviewState(_ state: PanelState, for panelID: Panel.ID) {
        slot(for: panelID).state = state
    }

    // MARK: - Lifecycle

    /// Runs every panel now, starts their timers and follows the refresh signals.
    public func start(panels newPanels: [Panel]) {
        isStarted = true
        replacePanels(newPanels)
        for panel in newPanels {
            refresh(panel.id)
            scheduleTimer(for: panel)
        }
        startSignals()
    }

    /// Follows an edited dashboard: removed panels stop, new panels run, a panel whose SQL changed re-runs at
    /// once, a changed refresh interval restarts the timer and changed options reshape the cached result.
    public func update(panels newPanels: [Panel]) {
        let old = panels
        replacePanels(newPanels)
        for panel in newPanels {
            guard let previous = old[panel.id] else {
                if isStarted {
                    refresh(panel.id)
                    scheduleTimer(for: panel)
                }
                continue
            }
            if previous.sql != panel.sql || previous.options != panel.options {
                forgetRung(panel.id)
            }
            if previous.sql != panel.sql {
                slot(for: panel.id).result = nil
                if isStarted {
                    refresh(panel.id)
                } else {
                    slot(for: panel.id).state = .idle
                }
            } else if previous.options != panel.options {
                reshape(panel)
            }
            if previous.refreshSeconds != panel.refreshSeconds {
                scheduleTimer(for: panel)
            }
        }
    }

    /// Cancels the timers, the signal subscription and runs in flight. Cached results stay for the next start.
    public func stop() {
        isStarted = false
        timers.values.forEach { $0.cancel() }
        timers = [:]
        // A cancelled run keeps its slot until it returns, so a restart cannot overlap it.
        runs.values.forEach { $0.cancel() }
        rerun.removeAll()
        signalTask?.cancel()
        signalTask = nil
        pendingSignalRefresh?.cancel()
        pendingSignalRefresh = nil
        pendingSignalTables = []
    }

    // MARK: - Refresh

    /// Runs the panel now, or once after the run in flight.
    public func refresh(_ panelID: Panel.ID) {
        guard panels[panelID] != nil else { return }
        guard runs[panelID] == nil else {
            rerun.insert(panelID)
            return
        }
        run(panelID)
    }

    public func refreshAll() {
        order.forEach(refresh)
    }

    /// The picker changed (D-119): later runs bind `range`, and every panel re-runs now when started.
    public func setTimeRange(_ range: DashboardTimeRange) {
        guard range != timeRange else { return }
        timeRange = range
        order.forEach(forgetRung)
        if isStarted {
            refreshAll()
        }
    }

    /// The dashboard's Home changed (D-160): later runs bind `home` as `:home`, and every panel re-runs now when
    /// started.
    public func setHome(_ home: HomeID?) {
        guard home != self.home else { return }
        self.home = home
        order.forEach(forgetRung)
        if isStarted {
            refreshAll()
        }
    }

    // MARK: - Private

    private func replacePanels(_ newPanels: [Panel]) {
        let ids = Set(newPanels.map(\.id))
        for id in order where !ids.contains(id) {
            timers.removeValue(forKey: id)?.cancel()
            runs[id]?.cancel()
            rerun.remove(id)
            forgetRung(id)
            slots[id]?.reset()
        }
        order = newPanels.map(\.id)
        panels = Dictionary(newPanels.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    private func run(_ panelID: Panel.ID) {
        guard let panel = panels[panelID] else { return }
        let slot = slot(for: panelID)
        if case .loaded = slot.state {} else {
            slot.state = .loading
        }
        slot.isRunning = true
        let query = query
        let clock = clock
        let parameters = timeRange.parameters(now: now(), home: home)
        let remembered = rungs[panelID]
        let epoch = rungEpochs[panelID, default: 0]
        runs[panelID] = Task { [weak self] in
            let outcome: Result<Shaped, any Error>
            do {
                let run = try await PanelBucketLadder.run(
                    panel, parameters: parameters, startingAt: remembered, budget: Dashboard.panelDeadline,
                    clock: clock, query: query
                )
                let data = await Self.shape(run.result, options: panel.options)
                outcome = .success(Shaped(run: run, options: panel.options, data: data))
            } catch {
                outcome = .failure(error)
            }
            self?.finish(panelID, sql: panel.sql, epoch: epoch, outcome: outcome)
        }
    }

    private func forgetRung(_ panelID: Panel.ID) {
        rungs[panelID] = nil
        rungEpochs[panelID, default: 0] += 1
    }

    /// Called inside the run's task, so `Task.isCancelled` is the run's own cancellation.
    private func finish(
        _ panelID: Panel.ID, sql: String, epoch: Int, outcome: Result<Shaped, any Error>
    ) {
        runs[panelID] = nil
        guard let panel = panels[panelID] else {
            slots[panelID]?.isRunning = false
            return
        }
        let slot = slot(for: panelID)
        let isCancelled = Task.isCancelled || outcome.isCancellation
        if !isCancelled, panel.sql == sql {
            if case let .success(shaped) = outcome, rungEpochs[panelID, default: 0] == epoch {
                rungs[panelID] = shaped.run.coarserBucket
            }
            apply(outcome, to: panel, slot: slot)
        } else if case .loading = slot.state {
            slot.state = .idle
        }
        if rerun.contains(panelID) == false {
            slot.isRunning = false
        }
        if rerun.remove(panelID) != nil {
            run(panelID)
        }
    }

    /// A run's result (and its bucket) with the data shaped from it for `options`.
    private struct Shaped: Sendable {
        var run: PanelQueryRun
        var options: PanelOptions
        var data: PanelData
    }

    /// `PanelData.make` off the main actor.
    @concurrent
    private nonisolated static func shape(_ result: QueryResult, options: PanelOptions) async -> PanelData {
        PanelData.make(result, options: options)
    }

    private func apply(_ outcome: Result<Shaped, any Error>, to panel: Panel, slot: PanelSlot) {
        switch outcome {
        case let .success(shaped):
            let result = shaped.run.result
            // Options edited while the query ran: reshape for the panel as it is now.
            let data = shaped.options == panel.options ? shaped.data : PanelData.make(result, options: panel.options)
            slot.result = result
            slot.setCoarserBucket(shaped.run.coarserBucket)
            slot.state = .loaded(data, updatedAt: now(), isTruncated: result.isTruncated)
        case let .failure(error):
            slot.result = nil
            slot.setCoarserBucket(nil)
            slot.state = Self.state(for: error)
        }
    }

    static func state(for error: any Error) -> PanelState {
        guard let error = error as? QueryError else {
            return .failed(message: String(describing: error), offset: nil)
        }
        if case let .timedOut(duration) = error.kind {
            return .timedOut(duration)
        }
        return .failed(message: error.message, offset: error.offset)
    }

    private func reshape(_ panel: Panel) {
        let slot = slot(for: panel.id)
        guard let result = slot.result, case let .loaded(_, updatedAt, isTruncated) = slot.state else { return }
        slot.state = .loaded(
            PanelData.make(result, options: panel.options), updatedAt: updatedAt, isTruncated: isTruncated
        )
    }

    private func scheduleTimer(for panel: Panel) {
        timers.removeValue(forKey: panel.id)?.cancel()
        guard isStarted, let seconds = panel.refreshSeconds else { return }
        let interval = Duration.seconds(max(seconds, Panel.minimumRefreshSeconds))
        let clock = clock
        let id = panel.id
        timers[id] = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await clock.sleep(for: interval)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                refresh(id)
            }
        }
    }

    private func takeSignals() -> AsyncStream<DashboardRefreshSignal>? {
        switch signalSource {
        case let .once(stream):
            signalSource = .once(nil)
            return stream
        case let .factory(make):
            return make()
        }
    }

    private func startSignals() {
        guard signalTask == nil, let stream = takeSignals() else { return }
        signalTask = Task { [weak self] in
            for await signal in stream {
                guard let self, !Task.isCancelled else { return }
                handle(signal)
            }
        }
    }

    func handle(_ signal: DashboardRefreshSignal) {
        signalsReceived += 1
        switch signal {
        case .deviceLog:
            scheduleSignalRefresh(of: Self.deviceLogTables)
        case .flowRuns:
            scheduleSignalRefresh(of: Self.flowRunTables)
        case .storeWrite:
            // Wave 2 (task 8.18): refresh the panels reading that `user_<table>`.
            break
        }
    }

    /// Refreshes the panels reading `tables` `coalesceWindow` after the first signal of a burst (at the window's end,
    /// so the run sees every row that landed in it); later signals join the pending refresh (adding their tables)
    /// rather than pushing it back, and the first signal after it opens a new window. Device-log flushes and finished
    /// runs share the one window. User refreshes (toolbar, range, save, open) run at once through ``refresh(_:)`` and
    /// leave a pending window alone (D-119 note 2026-11-14).
    private func scheduleSignalRefresh(of tables: Set<String>) {
        pendingSignalTables.formUnion(tables)
        guard pendingSignalRefresh == nil else { return }
        let clock = clock
        let window = coalesceWindow
        pendingSignalRefresh = Task { [weak self] in
            do {
                try await clock.sleep(for: window)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            pendingSignalRefresh = nil
            let changed = pendingSignalTables
            pendingSignalTables = []
            for id in order where !tablesRead(for: id).isDisjoint(with: changed) {
                refresh(id)
            }
        }
    }
}

private extension Result where Failure == any Error {
    var isCancellation: Bool {
        if case let .failure(error) = self {
            error is CancellationError
        } else {
            false
        }
    }
}
