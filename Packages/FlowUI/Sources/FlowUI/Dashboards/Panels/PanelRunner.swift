// PanelRunner — runs a dashboard's panel queries, caches their results and keeps them fresh (ADR 0031 §6): a
// per-panel `refresh_seconds` timer while started, device-log flushes coalesced to one refresh a second for the
// panels that read the log, and manual refreshes. One run per panel at a time; a refresh asked for during a run
// is remembered and runs once after it. Every run binds the dashboard's time range at that moment (D-119), so a
// preset such as "Last 24 h" moves with each refresh; changing the range re-runs every panel.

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

@MainActor
@Observable
public final class PanelRunner {
    /// Runs one panel with the values of its `:from`, `:to` and `:bucket_seconds` (bound only when named).
    public typealias Query = @Sendable (Panel, PanelQueryParameters) async throws -> QueryResult

    /// Tables whose rows the device log writes: a panel reading any of them refreshes on a flush (ADR 0031 §6).
    public static let deviceLogTables: Set<String> = ["device_state_log", "devices_cache", "builtin_device_events"]
    /// Device-log flushes closer together than this produce one refresh.
    public static let signalCoalesceWindow: Duration = .seconds(1)

    public private(set) var states: [Panel.ID: PanelState] = [:]
    /// Panels with a query in flight (the card shows a small progress mark over loaded data).
    public private(set) var runningPanels: Set<Panel.ID> = []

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
    @ObservationIgnored private var results: [Panel.ID: QueryResult] = [:]
    @ObservationIgnored private var timers: [Panel.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var runs: [Panel.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var rerun: Set<Panel.ID> = []
    @ObservationIgnored private var signalTask: Task<Void, Never>?
    @ObservationIgnored private var pendingSignalRefresh: Task<Void, Never>?
    @ObservationIgnored public private(set) var isStarted = false
    /// The open dashboard's range; ``setTimeRange(_:)`` changes it and re-runs the panels.
    @ObservationIgnored public private(set) var timeRange = DashboardTimeRange.defaultRange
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

    /// Runs panels through ``runPanel(_:_:runtime:)`` and follows
    /// ``AppRuntime/dashboardRefreshSignals()``.
    public convenience init(runtime: AppRuntime) {
        self.init(
            query: { panel, parameters in try await PanelRunner.runPanel(panel, parameters, runtime: runtime) },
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

    /// A panel query on the runtime's user tables: named parameters, the panel deadline, the row cap
    /// (ADR 0031 §3). The one panel query path (the editor preview uses it too). Throws
    /// ``AppRuntimeError/notRunning`` while the runtime is stopped.
    nonisolated static func runPanel(
        _ panel: Panel, _ parameters: PanelQueryParameters, runtime: AppRuntime
    ) async throws -> QueryResult {
        guard let tables = await runtime.userTables else { throw AppRuntimeError.notRunning }
        return try await tables.query(sql: panel.sql, parameters: parameters, deadline: Dashboard.panelDeadline)
    }

    // MARK: - Reading

    public func state(for panelID: Panel.ID) -> PanelState {
        states[panelID] ?? .idle
    }

    public func isRunning(_ panelID: Panel.ID) -> Bool {
        runningPanels.contains(panelID)
    }

    /// The tables the panel's last successful run read; empty before one.
    public func tablesRead(for panelID: Panel.ID) -> Set<String> {
        results[panelID]?.tablesRead ?? []
    }

    /// The panel's last successful result; `nil` before one or after a failure. The card reads it beside
    /// ``state(for:)``, which changes with it, for the "No time range" marker (D-119).
    public func result(for panelID: Panel.ID) -> QueryResult? {
        results[panelID]
    }

    /// Previews only: shows `state` without running anything.
    func setPreviewState(_ state: PanelState, for panelID: Panel.ID) {
        states[panelID] = state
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
            if previous.sql != panel.sql {
                results[panel.id] = nil
                if isStarted {
                    refresh(panel.id)
                } else {
                    states[panel.id] = .idle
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
            states[id] = nil
            results[id] = nil
        }
        order = newPanels.map(\.id)
        panels = Dictionary(newPanels.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    private func run(_ panelID: Panel.ID) {
        guard let panel = panels[panelID] else { return }
        if case .loaded = state(for: panelID) {} else {
            states[panelID] = .loading
        }
        runningPanels.insert(panelID)
        let query = query
        let parameters = timeRange.parameters(now: now())
        runs[panelID] = Task { [weak self] in
            let outcome: Result<QueryResult, any Error>
            do {
                outcome = try await .success(query(panel, parameters))
            } catch {
                outcome = .failure(error)
            }
            self?.finish(panelID, sql: panel.sql, outcome: outcome)
        }
    }

    /// Called inside the run's task, so `Task.isCancelled` is the run's own cancellation.
    private func finish(_ panelID: Panel.ID, sql: String, outcome: Result<QueryResult, any Error>) {
        runs[panelID] = nil
        runningPanels.remove(panelID)
        guard let panel = panels[panelID] else { return }
        let isCancelled = Task.isCancelled || outcome.isCancellation
        if !isCancelled, panel.sql == sql {
            apply(outcome, to: panel)
        } else if case .loading = state(for: panelID) {
            states[panelID] = .idle
        }
        if rerun.remove(panelID) != nil {
            run(panelID)
        }
    }

    private func apply(_ outcome: Result<QueryResult, any Error>, to panel: Panel) {
        switch outcome {
        case let .success(result):
            results[panel.id] = result
            states[panel.id] = .loaded(
                PanelData.make(result, options: panel.options), updatedAt: now(), isTruncated: result.isTruncated
            )
        case let .failure(error):
            results[panel.id] = nil
            states[panel.id] = Self.state(for: error)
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
        guard let result = results[panel.id], case let .loaded(_, updatedAt, isTruncated) = state(for: panel.id)
        else { return }
        states[panel.id] = .loaded(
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
            scheduleDeviceLogRefresh()
        case .storeWrite:
            // Wave 2 (task 8.18): refresh the panels reading that `user_<table>`.
            break
        }
    }

    /// Refreshes the device-log panels `coalesceWindow` after the first signal of a burst; later signals join
    /// the pending refresh rather than pushing it back.
    private func scheduleDeviceLogRefresh() {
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
            for id in order where !(results[id]?.tablesRead ?? []).isDisjoint(with: Self.deviceLogTables) {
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
