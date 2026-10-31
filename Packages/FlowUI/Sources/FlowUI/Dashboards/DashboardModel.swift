// DashboardModel — the Dashboards section's model (D-63, ADR 0031 §5–§6): loads (or creates) the "Home" dashboard
// through a `DashboardStore`, owns its `DashboardDocument`, says whether "Add humidity panels" is offered, carries
// the panel editor request (the sheet task 8.8 fills) and the toolbar's refresh signal (the panels of task 8.7
// observe `refreshGeneration`). `DashboardSession` keeps one model per `AppModel` so undo history and the menu
// commands survive switching sections.

import FlowEngine
import FlowServices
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

    @ObservationIgnored let store: any DashboardStore
    @ObservationIgnored let hasHumidityTable: @Sendable () async -> Bool
    @ObservationIgnored let hasHumidityEvents: @Sendable () async -> Bool
    @ObservationIgnored let autosaveDelay: Duration?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    /// `hasHumidityTable` and `hasHumidityEvents` are the two inputs of the D-63 humidity shortcut.
    public init(
        store: any DashboardStore,
        hasHumidityTable: @escaping @Sendable () async -> Bool = { false },
        hasHumidityEvents: @escaping @Sendable () async -> Bool = { false },
        autosaveDelay: Duration? = DashboardDocument.defaultAutosaveDelay
    ) {
        self.store = store
        self.hasHumidityTable = hasHumidityTable
        self.hasHumidityEvents = hasHumidityEvents
        self.autosaveDelay = autosaveDelay
    }

    /// The model the app uses: the runtime store, `user_humidity` from the user tables, humidity events from the
    /// device log's capabilities.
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
            }
        )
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
            document = DashboardDocument(
                dashboard: home,
                save: { try await store.save($0) },
                autosaveDelay: autosaveDelay
            )
            phase = .loaded
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    /// Saves pending edits (the section disappearing).
    public func flush() async {
        await document?.flush()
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

    public func toggleEditLayout() {
        document?.toggleEditingLayout()
    }

    public func refresh() {
        refreshGeneration += 1
    }
}

/// Keeps the section's model for the life of the app model it belongs to, so undo history and pending saves outlive
/// a section switch and the menu bindings (`ShellMenuBindings`) reach it.
@MainActor
public final class DashboardSession {
    /// The app-wide session (one window, as `MenuActionRelay.shared`); tests make their own.
    public static let shared = DashboardSession()

    public private(set) var model: DashboardModel?
    private weak var owner: AppModel?

    public init() {}

    /// The model for `app`, made with `make` the first time (or when `app` changed).
    public func model(for app: AppModel, make: () -> DashboardModel) -> DashboardModel {
        if let model, owner === app {
            return model
        }
        let made = make()
        model = made
        owner = app
        return made
    }

    /// The model, when it belongs to `app`.
    public func current(for app: AppModel) -> DashboardModel? {
        owner === app ? model : nil
    }
}
