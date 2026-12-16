// AppModel — the root of FlowUI's state (ADR 0027 §2): the Flow list, the open EditorDocument, the selected
// section, run-status dots, pane layout and theme. Flow CRUD is in AppModel+Flows.swift.

import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Observation
import os

/// The sidebar sections that switch the main area (DESIGN §10, D-30, D-34, D-35, D-63). Runs is not a section: it
/// switches to Flows and opens the drawer in all-Flows mode (D-26, D-76).
public enum AppSection: String, CaseIterable, Sendable, Hashable {
    // The sidebar lists the sections in this order (D-72: Dashboards above Flows); Settings is not a sidebar row.
    case dashboards
    case flows
    case devices
    case data
    case credentials
    /// The bundled user guides (ADR 0043, D-177): the last sidebar row, after Credentials.
    case docs
    case settings

    public var label: String {
        switch self {
        case .dashboards: "Dashboards"
        case .flows: "Flows"
        case .devices: "Devices"
        case .data: "Data"
        case .credentials: "Credentials"
        case .docs: "Docs"
        case .settings: "Settings"
        }
    }

    /// SF Symbol for the sidebar row.
    public var symbol: String {
        switch self {
        case .dashboards: "square.grid.2x2"
        case .flows: "point.3.connected.trianglepath.dotted"
        case .devices: "lightbulb"
        case .data: "tablecells"
        case .credentials: "key"
        case .docs: "book"
        case .settings: "gearshape"
        }
    }
}

/// Which runs the drawer lists (D-26).
public enum DrawerScope: Sendable, Hashable {
    case openFlow
    case allFlows
}

/// An exported `.flow.json` waiting to be saved.
public struct FlowExport: Sendable, Hashable {
    public var data: Data
    public var filename: String
}

/// Where loading the Flow list stands.
public enum LoadState: Sendable, Hashable {
    case idle
    case waitingForRuntime
    case loaded
    case failed(String)
}

/// The app's root model (ADR 0027 §2).
@MainActor
@Observable
public final class AppModel {
    static let logger = Logger(subsystem: "sereno.ui", category: "app")

    public let runtime: AppRuntime
    /// The 1 s status poll (health pill, first-launch sheet).
    public let observer: RuntimeObserver

    /// Every stored Flow, as last loaded or saved.
    public internal(set) var flows: [Flow] = []
    public var selectedSection: AppSection = .flows
    /// A table to open in Data with filters set, taken by the Data section when it shows (D-85 "View history").
    var pendingDataOpen: DataOpenRequest?
    public private(set) var openFlowID: FlowID?
    /// The open Flow's editor; `nil` when no Flow is open.
    public private(set) var document: EditorDocument?
    /// The sidebar dots: each Flow's last run.
    public internal(set) var runSummaries: [FlowID: FlowRunSummary] = [:]
    public internal(set) var loadState: LoadState = .idle
    public var searchText = ""
    /// A tag chip clicked in the list filters by it; `nil` shows every Flow.
    public var tagFilter: String?
    public var drawerScope: DrawerScope = .openFlow
    /// A run to select in the runs drawer (D-148, a click on an approval notification); `RunsModel` takes and clears
    /// it.
    var runSelectionRequest: RunSelectionRequest?
    /// A run asked for before the Flows loaded; `load()` shows it once they have.
    @ObservationIgnored var pendingRunReveal: RunSelectionRequest?
    /// The Flow whose sidebar row is in inline rename.
    public var renamingFlowID: FlowID?
    /// A shell text field has focus: the editing shortcuts (⌫, ⌘A, ⌘C/⌘X/⌘V, ⌘Z) stand down.
    public var isEditingText = false
    /// The sidebar has focus (⌘F searches the Flows list, DESIGN §10).
    public var sidebarActive = false
    /// A one-line message for the toast (errors, "Copied").
    public var message: String?
    /// The most recent "Test this action" outcome, by action slug (D-20, D-24: cleared when a run is selected).
    public var lastTestResult: (slug: Slug, result: ActionTestResult)?
    /// Counts "Test this action" presses and "Stop waiting" (D-166): a result whose count is no longer current is
    /// dropped, so a script that keeps running after Stop waiting never fills the result later.
    @ObservationIgnored var testGeneration = 0
    /// The selected run mapped onto the canvas (DESIGN §9, D-23); the runs drawer (6.8) sets it, `nil` clears.
    public var runOverlay: CanvasRunOverlay?
    public var homeKitSheetDismissed = false
    /// The Settings pane to show (the health pill opens `"homekit"`); Settings (task 6.10) reads and clears it.
    public var settingsPane: String?
    /// A finished export waiting for the save panel (`.fileExporter` in the shell). Backups and diagnostics
    /// (ADR 0029) reuse it: every slice-7 export is one JSON file.
    public var pendingExport: FlowExport?
    /// A `.flow.json` (or backup) chosen through File › Import…, a drop or the empty state, waiting for the import
    /// sheet (ADR 0029 §1, D-39); the Import task's `ImportSlot` observes it and clears it.
    public var pendingImport: URL?
    /// A whole `sereno.flow` document pasted with ⌘V on the Flows list with no Flow open (D-122, ADR 0036), waiting
    /// for the same import sheet; `ImportSlot` observes it and `clearPendingImport()` clears it with `pendingImport`.
    public var pendingPaste: Data?
    /// File › Import… (⌘⇧I) and the empty state: the Import task's `ImportSlot` presents `.fileImporter` on it.
    public var showsImportPicker = false
    /// What the host reports about login item, menu-bar mode, Dock icon, keep-awake and sleep/wake (ADR 0028).
    public var hostStatus = HostStatus()
    /// The host's services (ADR 0028); `NoHostServices` in previews and tests.
    @ObservationIgnored public let hostServices: any HostServices
    /// The palette's launcher (mode requests, the help sheet); one per model so ⌘K works without an open Flow.
    public let palette = PaletteLauncher()
    /// The open dashboard's model (D-72), made the first time the section shows and kept so its undo history and
    /// pending saves survive section switches; the View menu's dashboard commands read it (`ShellMenuBindings`).
    public internal(set) var dashboards: DashboardModel?
    /// The Dashboards list page's model (D-72), made with `dashboards` on first use.
    public internal(set) var dashboardList: DashboardListModel?
    /// The list page or the open dashboard; kept in memory so leaving the section and coming back returns to the
    /// same place (D-72). A launch reopens the dashboard in `ui.dashboards.lastOpen`, else the list.
    public var dashboardRoute: DashboardRoute = .list
    /// The Devices section's model, kept for the window's life so the table and an open device page survive section
    /// switches and Back / Forward can reopen them (D-101); tests replace it.
    public internal(set) var devicesModel: DevicesModel
    /// The Data section's model, kept like `devicesModel`: the open table and its filters survive section switches.
    var dataModel: DataModel
    /// The Credentials section's model while the section has one (`CredentialsView` sets it), so Back / Forward can
    /// stand down under its sheets (D-101). Replaced when the section builds a new one.
    var credentialsModel: CredentialsModel?
    /// The Docs section's model (ADR 0043), kept for the window's life: the page shown is a Back / Forward place.
    let docsModel: DocsModel
    /// The pending paste came from a Docs example's Open in Sereno (D-178): the import sheet says so.
    var importFromDocs = false
    /// The window's Back / Forward list (D-101); `AppModel+Navigation.swift` records and moves through it.
    var navigation = NavigationHistory(start: .flow(nil))
    /// The pane Settings shows while it is on screen (Settings reports it); `nil` otherwise.
    var settingsShownPane: SettingsPane?
    /// Settings › Custom capabilities rows open to their devices (D-135), for the window's life: the pane's model is
    /// rebuilt on each visit (Back from a device page included) and starts from this (`CustomCapabilitiesModel.live`).
    @ObservationIgnored var customCapabilitiesExpanded: Set<String> = []
    /// The dialogs views present from their own state (`.blocksNavigation(while:)`); any one up turns Back and
    /// Forward off (D-101).
    let navigationBlocker = NavigationBlocker()
    /// Settings › Approval channels, as last read (ADR 0040 §4): the Approval node's line and inspector read it.
    /// `nil` until the first read; reread on `RuntimeEvent.approvalsChanged` (`AppModel+Approvals`).
    public internal(set) var approvalChannels: [ApprovalChannelRecord]?
    /// Counts the reads of ``approvalChannels``. A channel's readiness also depends on the public URL and the
    /// credentials, which change without changing a record, so the inspector keys its readiness on this too.
    public internal(set) var approvalsRevision = 0
    /// The scripts folder's commands as last read (ADR 0042 §7): the Run Command inspector, node line, run history
    /// and import sheet read it. `nil` until the first read; reread on `RuntimeEvent.commandsChanged`
    /// (`AppModel+Commands`).
    public internal(set) var commandCatalog: CommandCatalogSnapshot?
    /// Where the catalog is read from: the runtime, or a fake in tests.
    @ObservationIgnored var commandsService: any CommandsService
    /// Drops a catalog read that finishes after a newer one.
    @ObservationIgnored var commandsGeneration = 0
    /// Turning off a Flow whose runs wait at an Approval asks first (D-145); the shell shows the sheet.
    public internal(set) var pendingDisable: PendingWaitingRunsConfirm?
    /// The home the window chose (D-157); `nil` follows the runtime's selection (`AppModel+Homes`).
    public internal(set) var homeSelection: HomeID?
    /// "Duplicate to home…" step 1 (D-159): the Flow whose target-home sheet is up.
    public var duplicateHomeRequest: FlowID?
    /// "Duplicate to home…" step 2: the Flow and target home the import sheet maps (`ImportSlot`).
    public var pendingDuplicate: DuplicateRequest?
    /// The one-time homes notice (D-161), as last read from the runtime; `nil` once dismissed.
    public internal(set) var homeNotice: HomeAssignmentNotice?
    /// The notice's "Review" sheet.
    public var showsHomeNoticeReview = false
    /// The scope last reconciled by `trackHomeScope()` (closing what the new home does not own).
    @ObservationIgnored var reconciledHomeScope: HomeID?

    public var sort: FlowSort {
        didSet { defaults.set(sort.rawValue, forKey: Keys.sort) }
    }

    public var layout: PaneLayout {
        didSet {
            guard layout != oldValue else { return }
            layout.save(to: defaults)
        }
    }

    public var theme: ThemePreference {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    /// "Don't show again" on the sleep banner (#33).
    public var sleepBannerDismissed: Bool {
        didSet { defaults.set(sleepBannerDismissed, forKey: Keys.sleepBannerDismissed) }
    }

    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let now: @MainActor () -> Date
    @ObservationIgnored let clipboard: (any FlowClipboard)?
    @ObservationIgnored let autosaveDelay: Duration?
    @ObservationIgnored let pollInterval: Duration
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var eventTask: Task<Void, Never>?

    enum Keys {
        static let sort = "ui.flows.sort"
        static let theme = "ui.theme"
        static let sleepBannerDismissed = "ui.sleepBannerDismissed"
        static let openFlowID = "ui.openFlowID"
        /// The slug of the dashboard the Dashboards section reopens on launch (D-72); absent means the list.
        static let lastOpenDashboard = "ui.dashboards.lastOpen"
    }

    /// The Dashboards model, made with `make` (the runtime-backed one by default) on first use.
    @discardableResult
    public func dashboardModel(make: (() -> DashboardModel)? = nil) -> DashboardModel {
        if let dashboards {
            return dashboards
        }
        let made = make?() ?? DashboardModel.live(runtime: runtime)
        made.onMissing = { [weak self] slug in self?.dashboardMissing(slug) }
        dashboards = made
        return made
    }

    /// The Dashboards list model, sharing the open-dashboard model's store, made on first use.
    @discardableResult
    public func dashboardListModel() -> DashboardListModel {
        if let dashboardList {
            return dashboardList
        }
        let section = dashboardModel()
        let made = DashboardListModel(store: section.store, section: section, defaults: defaults)
        made.windowHome = { [weak self] in self?.selectedHomeID }
        dashboardList = made
        return made
    }

    /// A list row's click: shows the dashboard with `slug` (D-72).
    public func openDashboard(_ slug: Slug) {
        selectedSection = .dashboards
        dashboardRoute = .open(slug)
        defaults.set(slug.rawValue, forKey: Keys.lastOpenDashboard)
    }

    /// The breadcrumb's first crumb: back to the list (D-72).
    public func showDashboardList() {
        dashboardRoute = .list
        defaults.removeObject(forKey: Keys.lastOpenDashboard)
    }

    /// The open dashboard no longer exists (deleted elsewhere): back to the list, nothing to reopen (D-72).
    func dashboardMissing(_ slug: Slug) {
        navigation.removeAll { $0 == .dashboard(slug) }
        guard dashboardRoute == .open(slug) else { return }
        showDashboardList()
    }

    /// Add dashboard (D-73, ⌘⇧N): shows the list page with the Add dashboard sheet.
    public func requestAddDashboard() {
        selectedSection = .dashboards
        showDashboardList()
        dashboardListModel().sheet = .add
    }

    public init(
        runtime: AppRuntime,
        observer: RuntimeObserver? = nil,
        services: (any HostServices)? = nil,
        docs: DocsSource = .none,
        defaults: UserDefaults = .standard,
        clipboard: (any FlowClipboard)? = nil,
        autosaveDelay: Duration? = EditorDocument.defaultAutosaveDelay,
        pollInterval: Duration = .milliseconds(100),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.runtime = runtime
        commandsService = runtime
        let observer = observer ?? RuntimeObserver(runtime: runtime)
        self.observer = observer
        hostServices = services ?? NoHostServices()
        self.defaults = defaults
        self.clipboard = clipboard
        self.autosaveDelay = autosaveDelay
        self.pollInterval = pollInterval
        self.now = now
        devicesModel = DevicesModel.live(runtime: runtime, observer: observer, defaults: defaults, clock: now)
        dataModel = DataModel(runtime: runtime, defaults: defaults, now: now)
        docsModel = DocsModel(source: docs, defaults: defaults)
        sort = defaults.string(forKey: Keys.sort).flatMap(FlowSort.init(rawValue:)) ?? .name
        theme = defaults.string(forKey: Keys.theme).flatMap(ThemePreference.init(rawValue:)) ?? .system
        sleepBannerDismissed = defaults.bool(forKey: Keys.sleepBannerDismissed)
        layout = PaneLayout.load(from: defaults)
        hostStatus = hostServices.status
        if let raw = defaults.string(forKey: Keys.lastOpenDashboard), let slug = Slug(rawValue: raw) {
            dashboardRoute = .open(slug)
        }
        hostServices.onStatusChange = { [weak self] status in self?.hostStatus = status }
        hostServices.onSettingsRequested = { [weak self] in self?.showSettings() }
        hostServices.onNavigationButton = { [weak self] direction in self?.navigate(direction) }
        hostServices.onRunRequested = { [weak self] flowID, runID in self?.showRun(runID, of: flowID) }
        navigation = NavigationHistory(start: currentPlace)
        trackPlace()
        trackHomeScope()
    }

    // MARK: - Lifecycle

    /// Starts the status poll and loads the Flows once the runtime is running (retrying until it is).
    public func start() {
        guard startTask == nil else { return }
        observer.start()
        // The Docs pages and index load off the main actor, so ⌘K's Docs group has them (D-173).
        docsModel.start()
        startTask = Task { [weak self] in
            await self?.load()
        }
    }

    /// Waits for `load` to finish (tests).
    public func waitUntilLoaded() async {
        await startTask?.value
    }

    /// Stops the poll and the event subscription; saves the open Flow.
    public func stop() async {
        startTask?.cancel()
        eventTask?.cancel()
        eventTask = nil
        await document?.flush()
    }

    private func load() async {
        loadState = .waitingForRuntime
        while !Task.isCancelled {
            let state = await runtime.status.state
            if state == .running {
                break
            }
            if case let .failed(message) = state {
                loadState = .failed(message)
                return
            }
            try? await Task.sleep(for: pollInterval)
        }
        guard !Task.isCancelled else { return }
        subscribeToEvents()
        await reload()
        await reloadApprovalChannels()
        await reloadCommandCatalog()
        await observer.refresh()
        await reloadHomeNotice()
        loadState = .loaded
        reconcileHomeScope()
        if openFlowID == nil {
            // Restoring the remembered Flow must not steal the section: a window opened from the status item's
            // "Settings…" (ADR 0028, D-41) already shows Settings before the Flows load.
            let section = selectedSection
            let remembered = defaults.string(forKey: Keys.openFlowID)
            let restored = flows.first { $0.id.description == remembered }
            open((restored ?? visibleFlows.first)?.id)
            selectedSection = section
        }
        if let reveal = pendingRunReveal {
            pendingRunReveal = nil
            showRun(reveal.runID, of: reveal.flowID)
        }
    }

    /// Reloads every Flow and its last run from the stores.
    public func reload() async {
        guard let repository = await runtime.flowRepository else { return }
        do {
            flows = try await repository.allFlows()
        } catch {
            report(error, doing: "load Flows")
            return
        }
        if let open = document?.flow, let index = flows.firstIndex(where: { $0.id == open.id }) {
            flows[index] = open
        }
        await repairUntitledSlugs()
        guard let runs = await runtime.runRepository else { return }
        for flow in flows {
            let last = try? await runs.runs(flowID: flow.id, limit: 1).first
            if let last {
                runSummaries[flow.id] = FlowRunSummary(run: last)
            } else if runSummaries[flow.id] == nil {
                runSummaries[flow.id] = .never
            }
        }
    }

    private func subscribeToEvents() {
        eventTask?.cancel()
        let stream = runtime.events()
        eventTask = Task { [weak self] in
            for await event in stream {
                self?.handle(event)
                if case let .flowsChangedInStore(ids) = event {
                    await self?.reloadChanged(ids)
                    await self?.reloadHomeNotice()
                }
                if case .approvalsChanged = event {
                    await self?.reloadApprovalChannels()
                }
                if case .commandsChanged = event {
                    await self?.reloadCommandCatalog()
                }
            }
        }
    }

    /// Updates the dots from a runtime event (runs start and finish).
    func handle(_ event: RuntimeEvent) {
        switch event {
        case let .runStarted(run, _), let .runFinished(run, _):
            runSummaries[run.flowID] = FlowRunSummary(run: run)
        case .executionStarted, .executionFinished, .storeWriteFailed, .flowsChangedInStore, .capabilityAliasesChanged,
             .mcpChanged, .approvalsChanged, .commandsChanged:
            break
        }
    }

    /// The runtime changed `ids` in the store (the ADR 0034 §7 legacy capability rewrite after a device's type
    /// became known): the list takes each stored Flow, and the open editor takes the rewritten capabilities without
    /// losing its own unsaved edits (``EditorDocument/adoptRewrittenCapabilities(from:)``), so its next save does
    /// not write the legacy slug back.
    func reloadChanged(_ ids: [FlowID]) async {
        guard let repository = await runtime.flowRepository else { return }
        for id in ids {
            let stored: Flow?
            do {
                stored = try await repository.flow(id: id)
            } catch {
                report(error, doing: "reload a Flow")
                continue
            }
            guard let stored else { continue }
            replace(stored)
            if let document, document.flow.id == id {
                document.adoptRewrittenCapabilities(from: stored)
            }
        }
    }

    // MARK: - Derived state

    /// The Flows with the open one as currently edited (its unsaved name shows in the list).
    public var currentFlows: [Flow] {
        guard let open = document?.flow else { return flows }
        return flows.map { $0.id == open.id ? open : $0 }
    }

    /// The sidebar list: searched, tag-filtered, sorted.
    /// The Flows of the selected home (D-158), with the open Flow's pending edits; every Flow with one home or none.
    public var homeFlows: [Flow] {
        let scope = homeScope
        return currentFlows.filter { HomeScope.contains($0.homeID, scope: scope) }
    }

    public var visibleFlows: [Flow] {
        FlowListing.visible(homeFlows, search: searchText, tag: tagFilter, sort: sort, runs: runSummaries)
    }

    public var allTags: [String] {
        FlowListing.tags(of: homeFlows)
    }

    public var status: RuntimeStatus {
        observer.status
    }

    public var healthSummary: HomeKitHealthSummary {
        HomeKitHealthSummary(status: observer.status)
    }

    /// The first-launch HomeKit sheet shows (#33).
    public var showsHomeKitPermission: Bool {
        get { HomeKitHealthSummary.needsHomeKitPermission(observer.status) && !homeKitSheetDismissed }
        set {
            if !newValue {
                homeKitSheetDismissed = true
            }
        }
    }

    public func flow(_ id: FlowID) -> Flow? {
        currentFlows.first { $0.id == id }
    }

    // MARK: - Opening

    /// Opens a Flow in the editor (flushing the previous one's pending edits); `nil` closes the editor.
    public func open(_ id: FlowID?) {
        guard id != openFlowID || (id != nil && document == nil) else { return }
        if let previous = document {
            previous.detachUndoManager()
            // A test listener ends with its Flow (ADR 0046 §5).
            Task {
                await previous.webhookListen.close()
                await previous.flush()
            }
        }
        openFlowID = id
        defaults.set(id?.description, forKey: Keys.openFlowID)
        guard let id, let flow = flows.first(where: { $0.id == id }) else {
            document = nil
            return
        }
        // Opening a Flow of another home switches the selection first (D-158), whatever opened it.
        reveal(home: flow.homeID)
        let document = EditorDocument(
            flow: flow,
            runtime: runtime,
            defaults: defaults,
            clipboard: clipboard,
            autosaveDelay: autosaveDelay,
            now: now
        )
        document.onSaved = { [weak self] saved in
            self?.replace(saved)
        }
        document.commands = self
        document.attach(undoManager: undoManager)
        let runtime = runtime
        let flowHome = homeName(flow.homeID)
        Task { [weak document] in
            let context = await runtime.validationContext(for: flow)
            let deviceHomes = await Self.deviceHomeNames(runtime)
            document?.validator = { flow in
                HomeScope.reworded(
                    flow.validate(context: context), flow: flow, deviceHomes: deviceHomes, flowHome: flowHome
                )
            }
            document?.credentialNames = await Set((try? runtime.secretStore?.names()) ?? [])
        }
        self.document = document
        selectedSection = .flows
    }

    /// Attaches the window's undo manager to the model and the open document.
    public func attach(undoManager manager: UndoManager?) {
        undoManager = manager
        document?.attach(undoManager: manager)
    }

    func replace(_ saved: Flow) {
        if let index = flows.firstIndex(where: { $0.id == saved.id }) {
            flows[index] = saved
        } else {
            flows.append(saved)
        }
    }

    // MARK: - Panes

    public func toggleSidebar() {
        layout.sidebarCollapsed.toggle()
    }

    public func toggleInspector() {
        layout.inspectorCollapsed.toggle()
    }

    /// ⌘3, the toolbar toggle and the View menu exist only in the Flows section (D-76).
    public var drawerAvailable: Bool {
        PaneLayout.drawerAvailable(in: selectedSection)
    }

    /// The drawer is on screen: Flows is selected and the remembered open flag is set (D-76).
    public var showsDrawer: Bool {
        layout.showsDrawer(in: selectedSection)
    }

    /// The toolbar's "Flows ▾" chooser: only while the sidebar is collapsed (D-77).
    public var showsFlowChooser: Bool {
        layout.showsFlowChooser
    }

    /// ⌘3: toggles the drawer, scoped to the open Flow. Does nothing outside Flows (D-76), where the drawer is
    /// hidden and its remembered state must not change.
    public func toggleDrawer() {
        guard drawerAvailable else { return }
        if !layout.drawerOpen {
            drawerScope = .openFlow
        }
        layout.drawerOpen.toggle()
    }

    /// The Runs sidebar row: switches to Flows (the drawer lives there, D-76), then opens the drawer in all-Flows
    /// mode (D-26).
    public func openRunsDrawer() {
        selectedSection = .flows
        drawerScope = .allFlows
        layout.drawerOpen = true
    }

    func report(_ error: any Error, doing what: String) {
        Self.logger.error("could not \(what, privacy: .public): \(String(describing: error), privacy: .public)")
        message = "Could not \(what)."
    }
}

// MARK: - Editor commands

extension AppModel: EditorCommandHandling {
    /// The toolbar Run (synthetic trigger event) or "Run from here" (DESIGN §9), after flushing pending edits so
    /// the run uses the Flow as shown.
    public func runFlow(_ flowID: FlowID, from slug: Slug?) {
        let runtime = runtime
        Task { [weak self] in
            await self?.document?.flush()
            do {
                if let slug {
                    _ = try await runtime.runFlow(flowID: flowID, from: slug)
                } else {
                    _ = try await runtime.runFlow(flowID: flowID)
                }
            } catch {
                self?.report(error, doing: "start the run")
            }
        }
    }

    /// "Test this action" (D-20): runs the single executor with the last input and publishes the result for
    /// the inspector's TEST RESULT section (task 6.7 renders it).
    public func testAction(_ flowID: FlowID, slug: Slug) {
        guard let action = document?.flow.action(slug) ?? flows.first(where: { $0.id == flowID })?.action(slug)
        else { return }
        let runtime = runtime
        testGeneration += 1
        let generation = testGeneration
        Task { [weak self] in
            await self?.document?.flush()
            let input = self?.document.flatMap { Self.testSampleInput(for: action, in: $0) }
            let result = await runtime.testAction(flowID: flowID, actionID: action.id, input: input)
            guard let self, generation == testGeneration else { return }
            lastTestResult = (slug, result)
        }
    }

    /// A test request chosen as the trigger's sample event stands in for the last run's input of a step straight after
    /// that trigger (ADR 0046 §8, D-45); `nil` keeps the runtime's own choice.
    static func testSampleInput(for action: Action, in document: EditorDocument) -> JSONValue? {
        guard let sample = document.webhookListen.chosenSample,
              document.flow.graph.incomingEdges(to: action.slug).contains(where: { $0.from == sample.slug })
        else { return nil }
        return sample.event
    }

    /// "Stop waiting" on a Run Command test (D-166): forgets the pending test; the script may keep running.
    public func stopWaitingForTest() {
        testGeneration += 1
    }

    public func openDevice(_: FlowID, slug _: Slug) {
        selectedSection = .devices
    }

    public func focusInspector() {
        layout.inspectorCollapsed = false
    }
}
