// DashboardModel — the open dashboard's model (D-72, ADR 0031 §5–§6): `open(slug:)` loads one dashboard through a
// `DashboardStore` (Home is created when missing), owns its `DashboardDocument` and the `PanelRunner`, says whether
// "Add humidity panels" is offered, carries the panel editor request and saves its result, and builds the editor's
// SQL autocomplete schema. Opening another dashboard flushes and closes the current one first (its undo history
// goes with it). `activate(slug:)` / `deactivate()` are the dashboard page's appear / disappear: the runner runs
// only while it shows, follows every panel edit through `DashboardDocument.onPanelsChange` and re-runs everything
// on Refresh (`refreshGeneration`). The toolbar's time range (D-119) is stored in the document, saved at once and
// handed to the runner, which re-runs every panel. `AppModel.dashboards` keeps the model so undo history survives
// switching
// sections and the menu commands reach it; the list page is `DashboardListModel`.

import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation
import Observation

/// What the panel editor sheet opens on (D-66; the sheet is task 8.8).
public enum PanelEditorRequest: Identifiable, Sendable, Hashable {
    /// "Add panel…": a new panel at the first free spot.
    case new
    /// ↩ or the panel menu's Edit…: an existing panel.
    case edit(Panel.ID)

    public var id: String {
        switch self {
        case .new: "new"
        case let .edit(id): "edit:\(id.uuidString)"
        }
    }
}

@MainActor
@Observable
public final class DashboardModel {
    public enum Phase: Sendable, Hashable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    /// The dashboard this model opens (``open(slug:)``); Home until another one is opened.
    public private(set) var slug: Slug = Dashboard.homeSlug
    /// The open dashboard's editor; `nil` until loaded.
    public private(set) var document: DashboardDocument?
    /// Where "Add humidity panels" reads from: the `user_humidity` table when it exists, else the device log
    /// when it has humidity events; `nil` hides the button (D-63, ADR 0032 §4).
    public private(set) var humiditySource: Dashboard.HumiditySource?
    /// The panel editor sheet (D-66); `DashboardsView` presents it.
    public var panelEditor: PanelEditorRequest?
    /// Bumped by Refresh (toolbar, menu); panels re-run their queries when it changes (ADR 0031 §6).
    public private(set) var refreshGeneration = 0
    /// The Custom… sheet of the time range picker (D-119); `DashboardSectionContent` presents it.
    public var isEditingCustomRange = false

    public var canAddHumidityPanels: Bool {
        document != nil && humiditySource != nil
    }

    /// Runs, caches and refreshes the open dashboard's panels; the cards read their state from it.
    public let runner: PanelRunner
    /// The panel editor's SQL autocomplete (the Data tab's model, D-66); its schema reloads when the editor opens.
    public let autocomplete = SQLAutocompleteModel()
    /// The section is on screen: the runner runs (set by ``activate()`` / ``deactivate()``).
    public private(set) var isActive = false

    /// Called when ``performLoad()`` finds no stored dashboard for the slug (deleted since it was last open); the
    /// app returns to the list and forgets the slug (D-72).
    @ObservationIgnored var onMissing: (@MainActor (Slug) -> Void)?
    @ObservationIgnored let store: any DashboardStore
    @ObservationIgnored let hasHumidityTable: @Sendable () async -> Bool
    @ObservationIgnored let hasHumidityEvents: @Sendable () async -> Bool
    /// Runs one panel's query: the editor's preview (the runner has its own copy).
    @ObservationIgnored public let panelQuery: PanelRunner.Query
    @ObservationIgnored let loadSchema: @Sendable () async -> [SQLSchemaTable]
    @ObservationIgnored let autosaveDelay: Duration?
    /// The clock the editor preview's range is computed from (the runner has its own).
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    /// `hasHumidityTable` and `hasHumidityEvents` are the two inputs of the D-63 humidity shortcut. `panelQuery`
    /// runs the editor's preview and, without a `runner`, backs a runner that follows no refresh signals.
    /// `loadSchema` lists the tables and columns the editor's autocomplete offers.
    public init(
        store: any DashboardStore,
        hasHumidityTable: @escaping @Sendable () async -> Bool = { false },
        hasHumidityEvents: @escaping @Sendable () async -> Bool = { false },
        panelQuery: @escaping PanelRunner.Query = DashboardModel.emptyQuery,
        runner: PanelRunner? = nil,
        loadSchema: @escaping @Sendable () async -> [SQLSchemaTable] = { [] },
        autosaveDelay: Duration? = DashboardDocument.defaultAutosaveDelay,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.hasHumidityTable = hasHumidityTable
        self.hasHumidityEvents = hasHumidityEvents
        self.panelQuery = panelQuery
        self.runner = runner ?? PanelRunner(query: panelQuery, signals: nil)
        self.loadSchema = loadSchema
        self.autosaveDelay = autosaveDelay
        self.now = now
    }

    /// The result of the default `panelQuery` (previews): no columns, no rows.
    public nonisolated static let emptyResult = QueryResult(columns: [], rows: [], isTruncated: false, duration: .zero)

    /// The default `panelQuery`: always ``emptyResult``. A nonisolated function, not a default-argument closure:
    /// that closure took the initialiser's main-actor isolation and crashed when the runner called it off the main
    /// actor (found by the first test that started a runner on the default query, D-72).
    @Sendable
    public nonisolated static func emptyQuery(
        _: Panel, _: PanelQueryParameters, _: Duration
    ) async throws -> QueryResult {
        emptyResult
    }

    /// The model the app uses: the runtime store, `user_humidity` from the user tables, humidity events from the
    /// device log's capabilities, panel queries through `PanelRunner.runPanel` and a runner that follows the
    /// device log (`PanelRunner(runtime:)`).
    public static func live(runtime: AppRuntime) -> DashboardModel {
        DashboardModel(
            store: RuntimeDashboardStore(runtime: runtime),
            hasHumidityTable: {
                guard let tables = await runtime.userTables,
                      let list = try? await tables.listTables() else { return false }
                return list.contains { $0.name == "humidity" }
            },
            hasHumidityEvents: {
                guard let log = await runtime.deviceLog,
                      let capabilities = try? await log.distinctCapabilities() else { return false }
                return capabilities.contains("humidity")
            },
            panelQuery: { panel, parameters, deadline in
                try await PanelRunner.runPanel(panel, parameters, deadline: deadline, runtime: runtime)
            },
            runner: PanelRunner(runtime: runtime),
            loadSchema: { await Self.schema(runtime: runtime) }
        )
    }

    /// The autocomplete schema as the Data tab builds it (`DataModel.rebuildSchema`): every user table with its
    /// columns, then the built-in device-log views.
    nonisolated static func schema(runtime: AppRuntime) async -> [SQLSchemaTable] {
        var schema: [SQLSchemaTable] = []
        if let tables = await runtime.userTables, let list = try? await tables.listTables() {
            for info in list {
                let columns = await (try? tables.schema(of: info.name)) ?? []
                schema.append(SQLSchemaTable(
                    name: info.name, rowCount: info.rowCount, columns: columns.map(GridColumn.init)
                ))
            }
        }
        if let stats = try? await runtime.deviceLogStats() {
            schema.append(SQLSchemaTable(
                name: BuiltInTable.deviceEvents, rowCount: stats.rows,
                columns: BuiltInTable.viewColumns(of: BuiltInTable.deviceEvents)
            ))
        }
        if let tables = await runtime.userTables {
            for view in BuiltInTable.runViews {
                guard let stats = try? await tables.query(sql: BuiltInTable.runViewStatsSQL(of: view), limit: 1)
                else { continue }
                let summary = BuiltInTable.runViewSummary(view, stats: stats)
                schema.append(SQLSchemaTable(
                    name: view, rowCount: summary.info.rowCount, columns: BuiltInTable.viewColumns(of: view)
                ))
            }
        }
        return schema
    }

    // MARK: Lifecycle

    /// Loads ``slug`` once (Home is created when missing), then re-checks the humidity inputs; later calls only
    /// re-check. Concurrent calls share one load.
    public func load() async {
        if document == nil {
            if let loadTask {
                await loadTask.value
            } else {
                let task = Task { await self.performLoad() }
                loadTask = task
                await task.value
                loadTask = nil
            }
        }
        await refreshHumidityAvailability()
    }

    private func performLoad() async {
        phase = .loading
        do {
            let target = slug
            let found: Dashboard? = if target == Dashboard.homeSlug {
                try await store.ensureHome()
            } else {
                try await store.load(slug: target)
            }
            guard let stored = found else {
                onMissing?(target)
                throw DashboardStoreError("The dashboard “\(target)” no longer exists.")
            }
            let store = store
            let document = DashboardDocument(
                dashboard: stored,
                save: { try await store.save($0) },
                autosaveDelay: autosaveDelay
            )
            let runner = runner
            document.onPanelsChange = { runner.update(panels: $0) }
            runner.setTimeRange(DashboardTimeRange.resolved(stored.timeRange))
            runner.setHome(stored.homeID)
            self.document = document
            phase = .loaded
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    /// Saves pending edits (the section disappearing).
    public func flush() async {
        await document?.flush()
    }

    /// Opens the dashboard with `slug`: the open one is kept (only re-checked); another one is flushed, its runner
    /// stopped and its document closed before `slug` loads (D-72).
    public func open(slug: Slug) async {
        if let loadTask {
            await loadTask.value
        }
        if slug != self.slug {
            await close()
            self.slug = slug
        } else if case .failed = phase {
            phase = .idle
        }
        await load()
    }

    /// Saves and closes the open dashboard: stops the runner, detaches the undo manager, drops the document.
    public func close() async {
        runner.stop()
        guard let document else { return }
        await document.flush()
        document.detachUndoManager()
        document.onPanelsChange = nil
        if self.document === document {
            self.document = nil
            panelEditor = nil
            isEditingCustomRange = false
            phase = .idle
        }
    }

    /// The list deleted `slug`: when it is open, its document is dropped without saving so a pending autosave
    /// cannot write it back.
    public func discard(slug: Slug) {
        guard slug == self.slug, let document else { return }
        runner.stop()
        document.cancelAutosave()
        document.detachUndoManager()
        document.onPanelsChange = nil
        self.document = nil
        panelEditor = nil
        isEditingCustomRange = false
        phase = .idle
    }

    /// The dashboard page appeared: opens `slug` (or re-checks the open one), then starts the runner on its
    /// panels. A ``deactivate()`` while the load is in flight wins, so a hidden page never starts the runner.
    public func activate(slug: Slug) async {
        isActive = true
        await open(slug: slug)
        guard isActive, !Task.isCancelled, self.slug == slug, let document, !runner.isStarted else { return }
        runner.start(panels: document.dashboard.panels)
    }

    /// ``activate(slug:)`` on the dashboard this model already opens.
    public func activate() async {
        await activate(slug: slug)
    }

    /// The section disappeared: stops the runner (cached results stay for the next ``activate()``).
    public func deactivate() {
        isActive = false
        runner.stop()
    }

    /// Reloads the editor's autocomplete schema (the editor opening).
    public func reloadSchema() async {
        autocomplete.schema = await loadSchema()
    }

    public func refreshHumidityAvailability() async {
        if await hasHumidityTable() {
            humiditySource = .userTable
        } else if await hasHumidityEvents() {
            humiditySource = .deviceLog
        } else {
            humiditySource = nil
        }
    }

    // MARK: Time range (D-119)

    /// The open dashboard's range: the stored one, or Last 24 h.
    public var timeRange: DashboardTimeRange {
        DashboardTimeRange.resolved(document?.dashboard.timeRange)
    }

    /// The picker: stores and saves the range at once and re-runs every panel. Picking the default stores it too,
    /// so the document says what the user chose.
    public func setTimeRange(_ range: DashboardTimeRange) {
        guard let document else { return }
        document.setTimeRange(range.json)
        runner.setTimeRange(range)
    }

    /// The editor's preview query: the panel with the range's values at the moment it runs, climbing to coarser
    /// buckets like the card does (D-119 note 2026-11-14; a preview always starts from the span's own rung), and the
    /// dashboard's home as `:home`.
    public var previewQuery: PanelEditorModel.Preview {
        Self.previewQuery(panelQuery, range: timeRange, home: document?.dashboard.homeID, now: now)
    }

    /// Built off the main actor so the closure does not take the model's isolation (see ``emptyQuery(_:_:_:)``).
    nonisolated static func previewQuery(
        _ query: @escaping PanelRunner.Query, range: DashboardTimeRange, home: HomeID? = nil,
        now: @escaping @Sendable () -> Date, clock: any Clock<Duration> = ContinuousClock()
    ) -> PanelEditorModel.Preview {
        { panel in
            try await PanelBucketLadder.run(
                panel, parameters: range.parameters(now: now(), home: home), budget: Dashboard.panelDeadline,
                clock: clock, query: query
            )
        }
    }

    // MARK: Home (D-160)

    /// The open dashboard's home (`nil` = All homes).
    public var home: HomeID? {
        document?.dashboard.homeID
    }

    /// Binds the open dashboard to `home` (`nil` = All homes): an edit saved like the range (no undo entry), and
    /// every panel re-runs with the new `:home`.
    public func setHome(_ home: HomeID?) {
        guard let document, document.dashboard.homeID != home else { return }
        document.setHome(home)
        runner.setHome(home)
    }

    // MARK: Commands

    /// "Add humidity panels" (D-63): the three ADR 0032 §4 panels over the available source, as one undo entry.
    public func addHumidityPanels() {
        guard let document, let humiditySource else { return }
        document.addPanels(Dashboard.humidityPanels(source: humiditySource))
    }

    /// "Add panel" (D-73): opens the panel editor on a new panel.
    public func requestAddPanel() {
        guard document != nil else { return }
        panelEditor = .new
    }

    /// ↩ / Edit…: opens the panel editor on `id`.
    public func requestEdit(_ id: Panel.ID) {
        guard document?.dashboard.panel(id) != nil else { return }
        panelEditor = .edit(id)
    }

    /// The panel the editor opens on: a new one at the first free spot, or a copy of the edited one; `nil` when
    /// there is no document or the panel is gone.
    public func editorPanel(for request: PanelEditorRequest) -> Panel? {
        guard let document else { return nil }
        switch request {
        case .new: return document.makeNewPanel()
        case let .edit(id): return document.dashboard.panel(id)
        }
    }

    /// The editor's Save (D-66): adds the new panel or replaces the edited one (one undo entry), then closes.
    public func savePanel(_ panel: Panel, for request: PanelEditorRequest) {
        switch request {
        case .new: document?.addPanel(panel)
        case .edit: document?.updatePanel(panel)
        }
        panelEditor = nil
    }

    /// The card menu's Duplicate (D-65) and Edit › Duplicate, ⌘D (D-120): the copy lands in the first free place and
    /// becomes the selection, as on the canvas. Returns the copy's id.
    @discardableResult
    public func duplicatePanel(_ id: Panel.ID) -> Panel.ID? {
        document?.duplicatePanel(id)
    }

    /// Refresh (toolbar, ⌘⌥R): bumps `refreshGeneration` and re-runs every panel while the section shows.
    public func refresh() {
        refreshGeneration += 1
        if runner.isStarted {
            runner.refreshAll()
        }
    }
}
