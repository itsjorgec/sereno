// DashboardModel — the Dashboards section's model (D-63, ADR 0031 §5–§6): loads (or creates) the "Home" dashboard
// through a `DashboardStore`, owns its `DashboardDocument` and the dashboard's `PanelRunner`, says whether "Add
// humidity panels" is offered, carries the panel editor request and saves its result, and builds the editor's SQL
// autocomplete schema. `activate()` / `deactivate()` are the section's appear / disappear: the runner runs only
// while the section shows, follows every panel edit through `DashboardDocument.onPanelsChange` and re-runs
// everything on Refresh (`refreshGeneration`). `AppModel.dashboards` keeps the model so undo history survives
// switching sections and the menu commands reach it.

import FlowEngine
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
    /// The open dashboard's editor; `nil` until loaded.
    public private(set) var document: DashboardDocument?
    /// Where "Add humidity panels" reads from: the `user_humidity` table when it exists, else the device log
    /// when it has humidity events; `nil` hides the button (D-63, ADR 0032 §4).
    public private(set) var humiditySource: Dashboard.HumiditySource?
    /// The panel editor sheet (D-66); `DashboardsView` presents it.
    public var panelEditor: PanelEditorRequest?
    /// Bumped by Refresh (toolbar, menu); panels re-run their queries when it changes (ADR 0031 §6).
    public private(set) var refreshGeneration = 0

    public var canAddHumidityPanels: Bool {
        document != nil && humiditySource != nil
    }

    /// Runs, caches and refreshes the open dashboard's panels; the cards read their state from it.
    public let runner: PanelRunner
    /// The panel editor's SQL autocomplete (the Data tab's model, D-66); its schema reloads when the editor opens.
    public let autocomplete = SQLAutocompleteModel()
    /// The section is on screen: the runner runs (set by ``activate()`` / ``deactivate()``).
    public private(set) var isActive = false

    @ObservationIgnored let store: any DashboardStore
    @ObservationIgnored let hasHumidityTable: @Sendable () async -> Bool
    @ObservationIgnored let hasHumidityEvents: @Sendable () async -> Bool
    /// Runs one panel's query: the editor's preview (the runner has its own copy).
    @ObservationIgnored public let panelQuery: PanelRunner.Query
    @ObservationIgnored let loadSchema: @Sendable () async -> [SQLSchemaTable]
    @ObservationIgnored let autosaveDelay: Duration?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    /// `hasHumidityTable` and `hasHumidityEvents` are the two inputs of the D-63 humidity shortcut. `panelQuery`
    /// runs the editor's preview and, without a `runner`, backs a runner that follows no refresh signals.
    /// `loadSchema` lists the tables and columns the editor's autocomplete offers.
    public init(
        store: any DashboardStore,
        hasHumidityTable: @escaping @Sendable () async -> Bool = { false },
        hasHumidityEvents: @escaping @Sendable () async -> Bool = { false },
        panelQuery: @escaping PanelRunner.Query = { _ in DashboardModel.emptyResult },
        runner: PanelRunner? = nil,
        loadSchema: @escaping @Sendable () async -> [SQLSchemaTable] = { [] },
        autosaveDelay: Duration? = DashboardDocument.defaultAutosaveDelay
    ) {
        self.store = store
        self.hasHumidityTable = hasHumidityTable
        self.hasHumidityEvents = hasHumidityEvents
        self.panelQuery = panelQuery
        self.runner = runner ?? PanelRunner(query: panelQuery, signals: nil)
        self.loadSchema = loadSchema
        self.autosaveDelay = autosaveDelay
    }

    /// The result of the default `panelQuery` (previews): no columns, no rows.
    public nonisolated static let emptyResult = QueryResult(columns: [], rows: [], isTruncated: false, duration: .zero)

    /// The model the app uses: the runtime store, `user_humidity` from the user tables, humidity events from the
    /// device log's capabilities, panel queries through `AppRuntime.runPanelQuery` and a runner that follows the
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
            panelQuery: { panel in try await runtime.runPanelQuery(panel) },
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
            schema += BuiltInTable.all.map { name in
                SQLSchemaTable(name: name, rowCount: stats.rows, columns: BuiltInTable.viewColumns(of: name))
            }
        }
        return schema
    }

    // MARK: Lifecycle

    /// Loads Home once (creating it when missing), then re-checks the humidity inputs; later calls only re-check.
    /// Concurrent calls share one load.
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
            let home = try await store.ensureHome()
            let store = store
            let document = DashboardDocument(
                dashboard: home,
                save: { try await store.save($0) },
                autosaveDelay: autosaveDelay
            )
            let runner = runner
            document.onPanelsChange = { runner.update(panels: $0) }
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

    /// The section appeared: loads (or re-checks), then starts the runner on the dashboard's panels. A
    /// ``deactivate()`` while the load is in flight wins, so a hidden section never starts the runner.
    public func activate() async {
        isActive = true
        await load()
        guard isActive, !Task.isCancelled, let document, !runner.isStarted else { return }
        runner.start(panels: document.dashboard.panels)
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

    // MARK: Commands

    /// "Add humidity panels" (D-63): the three ADR 0032 §4 panels over the available source, as one undo entry.
    public func addHumidityPanels() {
        guard let document, let humiditySource else { return }
        document.addPanels(Dashboard.humidityPanels(source: humiditySource))
    }

    /// "Add panel…": opens the panel editor on a new panel.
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

    /// The panel menu's Duplicate (D-65).
    public func duplicatePanel(_ id: Panel.ID) {
        document?.duplicatePanel(id)
    }

    public func toggleEditLayout() {
        document?.toggleEditingLayout()
    }

    /// Refresh (toolbar, ⌘⌥R): bumps `refreshGeneration` and re-runs every panel while the section shows.
    public func refresh() {
        refreshGeneration += 1
        if runner.isStarted {
            runner.refreshAll()
        }
    }
}
