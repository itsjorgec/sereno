// RunsModel — the runs drawer's state (DESIGN §9, PRD §11.8; D-21–D-26): the scoped, paged, filtered run list,
// live updates from `AppRuntime.events()`, the selected run and step, and the canvas overlay it drives.

import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Observation

/// Which runs the drawer lists, resolved from `AppModel.drawerScope` and the open Flow (D-26).
public enum RunsScope: Sendable, Hashable {
    /// No Flow is open in open-Flow mode: nothing to list.
    case none
    case flow(FlowID)
    /// Every Flow's runs, or (D-158) only those of the Flows of one home while more than one home exists.
    case allFlows(home: HomeID?)

    /// Every Flow of every home.
    static let allFlows = RunsScope.allFlows(home: nil)

    var isAllFlows: Bool {
        if case .allFlows = self {
            true
        } else {
            false
        }
    }

    var flowID: FlowID? {
        if case let .flow(id) = self {
            id
        } else {
            nil
        }
    }

    /// `homeOf` is the home of a run's Flow (`nil` when unknown: shown, like a Flow without a home).
    func contains(_ run: Run, homeOf: (FlowID) -> HomeID? = { _ in nil }) -> Bool {
        switch self {
        case .none: false
        case let .flow(id): run.flowID == id
        case let .allFlows(home): HomeScope.contains(homeOf(run.flowID), scope: home)
        }
    }
}

@MainActor
@Observable
public final class RunsModel {
    public let app: AppModel

    /// Every loaded row, newest first (store-side filters applied; see `visibleRows`).
    public private(set) var rows: [RunRow] = []
    public private(set) var scope: RunsScope = .none
    public private(set) var hasMore = false
    public private(set) var isLoading = false
    /// Action types seen in this scope's runs: the action-type filter's choices (D-25).
    public private(set) var knownActionTypes: Set<ActionType> = []
    public var filters = RunFilters() {
        didSet {
            if filters != oldValue {
                reload()
            }
        }
    }

    public private(set) var selectedRunID: RunID?
    /// The selected run's executions (`RunRepository.executions(of:)`, kept current while it is live).
    public private(set) var selectedExecutions: [ActionExecution] = []
    public private(set) var selectedStepID: ExecutionID?
    public var eventTab: RunEventTab = .output
    /// What each run's Approval asked, by run (D-145): waiting rows, the Cancel confirm, the decided step's line.
    public internal(set) var approvals: [RunID: ApprovalSummary] = [:]
    /// The waiting run whose "Cancel run…" confirm is up (D-145).
    public internal(set) var pendingCancel: RunID?
    /// The clock the durations read; advanced every second while a run is live.
    public private(set) var now: Date

    @ObservationIgnored let clock: @MainActor () -> Date
    @ObservationIgnored public let calendar: Calendar
    @ObservationIgnored let tickInterval: Duration
    @ObservationIgnored var stepChosenByUser = false
    /// Seeded rows that never load or listen (previews).
    @ObservationIgnored var isStatic = false
    /// A re-run's id, selected as soon as its row exists (DESIGN §9 "Re-run … is selected").
    @ObservationIgnored var pendingSelection: RunID?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var executionsTask: Task<Void, Never>?
    @ObservationIgnored var approvalsTask: Task<Void, Never>?

    public init(
        app: AppModel,
        calendar: Calendar = .current,
        tickInterval: Duration = .seconds(1),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.app = app
        self.calendar = calendar
        self.tickInterval = tickInterval
        clock = now
        self.now = now()
    }

    // MARK: - Lifecycle

    /// Subscribes to runtime events, starts the live tick and loads the first page.
    public func start() {
        guard !isStatic else { return }
        if eventTask == nil {
            let stream = app.runtime.events()
            eventTask = Task { [weak self] in
                for await event in stream {
                    self?.handle(event)
                }
            }
        }
        if tickTask == nil {
            let interval = tickInterval
            tickTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: interval)
                    self?.tick()
                }
            }
        }
        syncScope(force: true)
        takeRunSelectionRequest()
    }

    /// The drawer closed: stop listening and take the run off the canvas.
    public func stop() {
        guard !isStatic else { return }
        eventTask?.cancel()
        tickTask?.cancel()
        loadTask?.cancel()
        executionsTask?.cancel()
        eventTask = nil
        tickTask = nil
        select(nil)
    }

    /// Waits for the current page load and executions fetch (tests, previews).
    public func settle() async {
        await loadTask?.value
        await executionsTask?.value
        await approvalsTask?.value
    }

    // MARK: - Scope and loading

    /// The scope `AppModel` asks for now.
    var requestedScope: RunsScope {
        switch app.drawerScope {
        case .allFlows: .allFlows(home: app.homeScope)
        case .openFlow: app.openFlowID.map(RunsScope.flow) ?? .none
        }
    }

    /// Re-reads `drawerScope` and the open Flow; reloads when the scope changed (or `force`).
    public func syncScope(force: Bool = false) {
        let requested = requestedScope
        guard force || requested != scope else { return }
        if requested != scope {
            knownActionTypes = []
            if let selected = selectedRow, !requested.contains(selected.run, homeOf: homeOf) {
                select(nil)
            }
        }
        scope = requested
        reload()
    }

    /// Drops the list and loads the first page again (filters or scope changed).
    public func reload() {
        generation += 1
        rows = []
        hasMore = false
        loadTask?.cancel()
        loadTask = nil
        guard scope != .none, !filters.statuses.isEmpty else { return }
        loadPage()
    }

    /// The next page ("Load more" / scrolling to the end).
    public func loadMore() {
        guard hasMore, !isLoading else { return }
        loadPage()
    }

    private func loadPage() {
        let generation = generation
        let scope = scope
        let filters = filters
        let last = rows.last?.run
        let cutoff = filters.date.cutoff(now: clock(), calendar: calendar)
        let runtime = app.runtime
        // One home's runs (D-158): the Flows of that home, and those not assigned yet.
        let include: Set<FlowID>? = if case let .allFlows(home?) = scope {
            Set(app.flows.filter { HomeScope.contains($0.homeID, scope: home) }.map(\.id))
        } else {
            nil
        }
        isLoading = true
        loadTask = Task { [weak self] in
            guard let repository = await runtime.runRepository else {
                self?.finishLoading([], hasMore: false, generation: generation)
                return
            }
            do {
                let request = PageRequest(
                    scope: scope, filters: filters, after: last, cutoff: cutoff, include: include
                )
                let page = try await Self.fetch(repository, request)
                guard !Task.isCancelled else { return }
                self?.finishLoading(page.rows, hasMore: page.hasMore, generation: generation)
            } catch {
                guard !Task.isCancelled else { return }
                self?.app.report(error, doing: "load runs")
                self?.finishLoading([], hasMore: false, generation: generation)
            }
        }
    }

    private func finishLoading(_ page: [RunRow], hasMore: Bool, generation: Int) {
        guard generation == self.generation else { return }
        let known = Set(rows.map(\.id))
        rows.append(contentsOf: page.filter { !known.contains($0.id) })
        rows.sort { $0.run.startedAt > $1.run.startedAt }
        for row in page {
            knownActionTypes.formUnion(row.actionTypes)
        }
        loadApprovals(for: page.map(\.run))
        self.hasMore = hasMore
        isLoading = false
        if let pending = pendingSelection, rows.contains(where: { $0.id == pending }) {
            select(pending)
        }
    }

    // MARK: - Derived

    /// The rows the list shows: every filter applied (status sets of several, date, live rows' types).
    public var visibleRows: [RunRow] {
        rows.filter { filters.matches($0, now: now, calendar: calendar) }
    }

    public var selectedRow: RunRow? {
        selectedRunID.flatMap { id in rows.first { $0.id == id } }
    }

    /// The Flow a run belongs to, as currently edited.
    public func flow(of run: Run) -> Flow? {
        if let document = app.document, document.flow.id == run.flowID {
            return document.flow
        }
        return app.flow(run.flowID)
    }

    public var steps: [RunStep] {
        guard let row = selectedRow else { return [] }
        return RunSteps.steps(selectedExecutions, flow: flow(of: row.run))
    }

    public var selectedStep: RunStep? {
        selectedStepID.flatMap { id in steps.first { $0.id == id } }
    }

    public var actionTypeChoices: [ActionType] {
        ActionType.allCases.filter { knownActionTypes.contains($0) || $0 == filters.actionType }
    }

    // MARK: - Selection

    /// Selects a run (D-22 auto-selects its step; D-24 clears the test result); `nil` deselects and clears the
    /// canvas overlay. In all-Flows mode the run's Flow is opened so the canvas can show the path.
    public func select(_ id: RunID?) {
        executionsTask?.cancel()
        executionsTask = nil
        selectedRunID = id
        selectedExecutions = []
        selectedStepID = nil
        stepChosenByUser = false
        if pendingSelection == id {
            pendingSelection = nil
        }
        guard let id, let row = rows.first(where: { $0.id == id }) else {
            selectedRunID = nil
            app.runOverlay = nil
            return
        }
        app.lastTestResult = nil
        if app.openFlowID != row.run.flowID {
            app.open(row.run.flowID)
        }
        updateOverlay()
        refreshExecutions()
    }

    /// A step clicked in the Steps pane (or its node on the canvas).
    public func selectStep(_ id: ExecutionID?) {
        stepChosenByUser = id != nil
        selectedStepID = id
        guard let execution = selectedExecutions.first(where: { $0.id == id }) else { return }
        if execution.status == .failed {
            eventTab = .error
        } else if eventTab == .error, execution.error == nil {
            eventTab = .output
        }
    }

    /// The canvas selection changed: a single node that executed in the selected run selects its (latest) step.
    public func canvasSelectionChanged(_ selection: Set<Slug>) {
        guard selection.count == 1, let slug = selection.first else { return }
        if let selected = selectedStep, selected.slug == slug {
            return
        }
        guard let step = steps.last(where: { $0.slug == slug }) else { return }
        selectStep(step.id)
    }

    /// Loads the selected run's executions, then re-applies D-22 (unless the user picked a step) and the overlay.
    func refreshExecutions() {
        guard let id = selectedRunID else { return }
        let runtime = app.runtime
        executionsTask?.cancel()
        executionsTask = Task { [weak self] in
            guard let repository = await runtime.runRepository,
                  let executions = try? await repository.executions(of: id),
                  !Task.isCancelled
            else { return }
            self?.applyExecutions(executions, for: id)
        }
    }

    func applyExecutions(_ executions: [ActionExecution], for id: RunID) {
        guard selectedRunID == id else { return }
        var merged = executions
        // Live events may be ahead of the store read; keep the newer copy of each execution.
        for current in selectedExecutions {
            if let index = merged.firstIndex(where: { $0.id == current.id }) {
                if merged[index].status == .running, current.status != .running {
                    merged[index] = current
                }
            } else {
                merged.append(current)
            }
        }
        selectedExecutions = merged
        if let index = rows.firstIndex(where: { $0.id == id }) {
            for execution in merged {
                rows[index].fold(execution)
            }
            knownActionTypes.formUnion(rows[index].actionTypes)
        }
        autoSelectStep()
        updateOverlay()
    }

    private func autoSelectStep() {
        if stepChosenByUser, selectedExecutions.contains(where: { $0.id == selectedStepID }) {
            return
        }
        stepChosenByUser = false
        guard let relevant = RunSteps.mostRelevant(selectedExecutions) else {
            selectedStepID = nil
            return
        }
        selectedStepID = relevant.id
        eventTab = relevant.tab
    }

    /// Sets `AppModel.runOverlay` from the selected run (D-23); clears it when the run's Flow is not open.
    func updateOverlay() {
        guard let row = selectedRow, let document = app.document, document.flow.id == row.run.flowID else {
            app.runOverlay = nil
            return
        }
        var overlay = RunPathHighlighter.overlay(run: row.run, executions: selectedExecutions, flow: document.flow)
        RunApprovals.annotate(
            &overlay, executions: selectedExecutions, flow: document.flow, summary: approvals[row.id],
            at: (now, calendar)
        )
        app.runOverlay = overlay
    }

    // MARK: - Commands

    /// "Re-run with this event" (DESIGN §9): a new run from the selected run's trigger event, selected as soon as
    /// it appears.
    public func rerunSelected() {
        guard let id = selectedRunID else { return }
        let runtime = app.runtime
        Task { [weak self] in
            do {
                let new = try await runtime.rerun(runID: id)
                self?.awaitSelection(of: new)
            } catch {
                self?.app.report(error, doing: "re-run with this event")
            }
        }
    }

    /// "Copy run JSON" (Steps pane header): the run and every step, pretty-printed. The button confirms itself (D-129).
    public func copySelectedRunJSON() {
        guard let row = selectedRow else { return }
        let value = RunJSON.run(row.run, flow: flow(of: row.run), steps: steps)
        CopyJSON.copyToPasteboard(CopyJSON.prettyString(value))
    }

    /// A step row's "Copy JSON": that step's `{input, output, error}`.
    public func copyStepJSON(_ step: RunStep) {
        CopyJSON.copyToPasteboard(CopyJSON.prettyString(RunJSON.stepIO(step.execution)))
        app.message = CopyJSON.toastMessage
    }

    func awaitSelection(of id: RunID) {
        if rows.contains(where: { $0.id == id }) {
            select(id)
        } else {
            pendingSelection = id
        }
    }

    /// "Test this action" from the Event pane (D-20): the inspector shows the result.
    public func testSelectedStep() {
        guard let row = selectedRow, let step = selectedStep, flow(of: row.run)?.action(step.slug) != nil else {
            return
        }
        app.testAction(row.run.flowID, slug: step.slug)
    }

    // MARK: - Live updates

    /// Folds one runtime event into the list and the selection (DESIGN §9 "the drawer streams").
    func handle(_ event: RuntimeEvent) {
        switch event {
        case let .runStarted(run, _): runStarted(run)
        case let .executionFinished(execution, _): executionChanged(execution)
        case let .runFinished(run, _): runFinished(run)
        case let .executionStarted(execution, _): executionChanged(execution)
        case .approvalsChanged: approvalsChanged()
        case .storeWriteFailed, .flowsChangedInStore, .capabilityAliasesChanged, .mcpChanged: break
        }
    }

    private func runStarted(_ run: Run) {
        guard scope.contains(run, homeOf: homeOf) else { return }
        if let index = rows.firstIndex(where: { $0.id == run.id }) {
            rows[index].run = run
        } else {
            rows.insert(RunRow(run: run), at: 0)
            rows.sort { $0.run.startedAt > $1.run.startedAt }
        }
        now = clock()
        if pendingSelection == run.id {
            select(run.id)
        }
    }

    /// An execution started or finished: fold it into its row and, when that run is selected, into the Steps
    /// pane. The event carries the whole execution, so nothing is re-read from the store.
    private func executionChanged(_ execution: ActionExecution) {
        guard let index = rows.firstIndex(where: { $0.id == execution.runID }) else { return }
        rows[index].fold(execution)
        knownActionTypes.formUnion(rows[index].actionTypes)
        guard selectedRunID == execution.runID else { return }
        if let existing = selectedExecutions.firstIndex(where: { $0.id == execution.id }) {
            // A late `executionStarted` never rolls a finished step back to running.
            if execution.status == .running, selectedExecutions[existing].status != .running {
                return
            }
            selectedExecutions[existing] = execution
        } else {
            selectedExecutions.append(execution)
        }
        autoSelectStep()
        updateOverlay()
    }

    private func runFinished(_ run: Run) {
        guard let index = rows.firstIndex(where: { $0.id == run.id }) else { return }
        rows[index].run = run
        now = clock()
        loadApprovals(for: [run])
        if selectedRunID == run.id {
            updateOverlay()
            refreshExecutions()
        }
    }

    /// The one-second tick: running durations advance; the selected live run re-reads its executions (the
    /// runtime reports finished executions only, so a step that just started shows up here).
    func tick() {
        let running = rows.contains { $0.run.status == .running }
        // Time left on a waiting row is in minutes counted down to its deadline, so a waiting run advances the clock
        // only when a time-left text changes (D-145), or at a wall-clock minute for the start times.
        if !running, rows.contains(where: { $0.run.status == .waiting }) {
            let current = clock()
            if timeLeftChanges(at: current)
                || Int(current.timeIntervalSince1970 / 60) != Int(now.timeIntervalSince1970 / 60)
            {
                now = current
                updateOverlay()
            }
            return
        }
        guard running else { return }
        now = clock()
        if selectedRow?.run.status == .running {
            refreshExecutions()
        }
    }
}

extension RunsModel {
    /// Whether any waiting run's "8 min left" / "Timing out…" reads differently at `date` than at ``now``.
    private func timeLeftChanges(at date: Date) -> Bool {
        rows.contains { row in
            guard row.run.status == .waiting, let expiresAt = approvals[row.id]?.expiresAt else { return false }
            return ApprovalRunText.timeLeftText(until: expiresAt, now: date)
                != ApprovalRunText.timeLeftText(until: expiresAt, now: now)
        }
    }

    // MARK: - Previews

    /// Fixed rows, optionally with one selected (previews; nothing loads or listens).
    func seed(_ seeded: [RunRow], executions: [RunID: [ActionExecution]], selecting id: RunID?) {
        isStatic = true
        scope = requestedScope
        rows = seeded.sorted { $0.run.startedAt > $1.run.startedAt }
        knownActionTypes = seeded.reduce(into: []) { $0.formUnion($1.actionTypes) }
        guard let id else { return }
        selectedRunID = id
        selectedExecutions = executions[id] ?? []
        autoSelectStep()
        updateOverlay()
    }
}

public extension RunsModel {
    /// Selects the run `AppModel.showRun(_:of:)` asked for (D-148), now or as soon as its row loads.
    func takeRunSelectionRequest() {
        guard !isStatic, let request = app.runSelectionRequest else { return }
        app.runSelectionRequest = nil
        awaitSelection(of: request.runID)
    }
}

extension RunsModel {
    /// The home of a run's Flow, for the all-Flows scope of one home.
    func homeOf(_ flowID: FlowID) -> HomeID? {
        app.flows.first { $0.id == flowID }?.homeID
    }

    /// One page of rows after `last` (see `RunPaging` for the same-millisecond rule).
    nonisolated static func fetch(
        _ repository: RunRepository,
        _ request: PageRequest
    ) async throws -> (rows: [RunRow], hasMore: Bool) {
        let limit = RunPaging.pageSize
        var cursor = request.after.map(RunCursor.init(run:))
        var rows: [RunRow] = []
        // A home's runs are the store's pages filtered to its Flows; pages are read until one is full or the store
        // has no more (the store has no home filter, so a home with few runs may read several pages).
        while true {
            let runs = try await repository.runs(
                flowID: request.scope.flowID,
                statuses: request.filters.storeStatuses,
                actionType: request.filters.actionType,
                after: request.cutoff,
                cursor: cursor,
                limit: limit
            )
            for run in runs where request.include?.contains(run.flowID) ?? true {
                let executions = try await repository.executions(of: run.id)
                rows.append(RunRow(run: run, executions: executions))
            }
            let more = RunPaging.hasMore(page: runs, limit: limit)
            guard more, rows.count < limit, let last = runs.last else {
                return (rows, more)
            }
            cursor = RunCursor(run: last)
        }
    }

    struct PageRequest: Sendable {
        var scope: RunsScope
        var filters: RunFilters
        var after: Run?
        var cutoff: Date?
        /// Only these Flows' runs; `nil` for every Flow.
        var include: Set<FlowID>?
    }
}
