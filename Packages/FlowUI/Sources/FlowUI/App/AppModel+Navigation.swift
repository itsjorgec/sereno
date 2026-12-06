// AppModel+Navigation — Back and Forward across the window (D-101). The current place is derived from the state the
// sections already keep (`selectedSection`, `openFlowID`, `devicesModel.openedID`, the Data model's table, filters and
// query mode, `dashboardRoute`, the Settings pane); one observation records it whenever it changes, whatever moved it
// (sidebar, a Flow or device opened, "View history in Data", ⌘K, a link), so no entry point edits the history itself.
// Changes made in one turn coalesce into one record. Back / Forward reopen a place through the same calls a click
// makes (`open(_:)`, `DevicesModel.open(_:)` / `closePage()`, the Data model's reset, `openDashboard(_:)`,
// `showSettings(pane:)`), then write the place actually reached into the shown entry, so the record that follows is
// an update in place, not a new visit. The rules for the list itself are in `NavigationHistory`. `showRun(_:of:)` is
// how the host opens a run from outside the window (a click on an approval notification, D-148).

import DeviceKit
import FlowEngine
import Foundation
import Observation

/// A run the runs drawer should select (D-148). Each request is new, so asking for the same run twice selects it again.
struct RunSelectionRequest: Equatable {
    let flowID: FlowID
    let runID: RunID
    let id = UUID()
}

extension AppModel {
    // MARK: - Opening a run from outside

    /// A plain click on an approval notification (D-148): Flows, the run's Flow open, the drawer open on that Flow and
    /// the waiting run selected (as soon as its row loads). Before the Flows load it waits for them; a Flow that is
    /// gone opens nothing.
    public func showRun(_ runID: RunID, of flowID: FlowID) {
        let request = RunSelectionRequest(flowID: flowID, runID: runID)
        guard loadState == .loaded else {
            pendingRunReveal = request
            return
        }
        guard flows.contains(where: { $0.id == flowID }) else { return }
        open(flowID)
        selectedSection = .flows
        drawerScope = .openFlow
        layout.drawerOpen = true
        runSelectionRequest = request
    }

    // MARK: - Where the window is

    /// The place on screen now.
    var currentPlace: NavigationPlace {
        switch selectedSection {
        case .flows:
            .flow(openFlowID)
        case .devices:
            devicesModel.openedID.map(NavigationPlace.device) ?? .devicesTable
        case .data:
            // A "View history in Data" request the section has not taken yet is already where the window is.
            pendingDataOpen.map { request in
                .dataTable(DataPlace(table: request.table, filters: request.filters, isQueryMode: false))
            } ?? dataModel.place
        case .dashboards:
            switch dashboardRoute {
            case .list: .dashboardList
            case let .open(slug): .dashboard(slug)
            }
        case .credentials:
            .credentials
        case .docs:
            .docs(docsModel.pageID)
        case .settings:
            .settings(settingsPane.flatMap(SettingsPane.init(deepLink:)) ?? settingsShownPane ?? .general)
        }
    }

    /// Follows `currentPlace`: each change schedules one record on the next main-actor turn, so the several
    /// assignments one navigation makes (a section and what opens in it) land as one entry.
    func trackPlace() {
        withObservationTracking {
            _ = currentPlace
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.recordCurrentPlace()
                self?.trackPlace()
            }
        }
    }

    /// Records the place on screen (D-101): a new location is appended and clears Forward, the same location updates
    /// its entry (filters, query mode, pane), a sibling device replaces it; entries whose target is gone are dropped.
    func recordCurrentPlace() {
        var history = navigation
        history.removeAll { !isAvailable($0) }
        history.record(currentPlace, isAvailable: isAvailable)
        if history != navigation {
            navigation = history
        }
    }

    // MARK: - Back and Forward

    /// The place Back would reopen; `nil` when there is none or Back is off (a sheet or the palette is up).
    var backPlace: NavigationPlace? {
        isNavigationBlocked ? nil : navigation.backTarget(isAvailable: isAvailable)
    }

    /// The place Forward would reopen; `nil` when there is none or Forward is off.
    var forwardPlace: NavigationPlace? {
        isNavigationBlocked ? nil : navigation.forwardTarget(isAvailable: isAvailable)
    }

    /// Back or Forward: the one path the toolbar arrows, ⌘[ / ⌘], View › Back / Forward and the mouse buttons share.
    func navigate(_ direction: NavigationDirection) {
        guard !isNavigationBlocked else { return }
        // A change made this turn (a filter chip just removed) belongs to the entry being left.
        recordCurrentPlace()
        var history = navigation
        let target = switch direction {
        case .back: history.back(isAvailable: isAvailable)
        case .forward: history.forward(isAvailable: isAvailable)
        }
        navigation = history
        if let target {
            restore(target)
        }
    }

    /// Reopens `place` through the calls a click makes; only what differs from the screen is touched, so reopening the
    /// place already shown re-runs nothing. Every reopening path is synchronous, so the place it reached is on screen
    /// when the switch returns: the shown entry takes that place at once, and the record observation schedules for
    /// the next turn finds it unchanged (an update in place, never a new visit that would clear Forward).
    func restore(_ place: NavigationPlace) {
        reopen(place)
        let reached = currentPlace
        if reached != navigation.current {
            navigation.updateCurrent(reached)
        }
    }

    private func reopen(_ place: NavigationPlace) {
        switch place {
        case let .flow(id):
            // "Flows with none open" is the section itself: going back to it never closes a Flow opened since; the
            // entry then names the Flow on screen (`restore`).
            if let id, id != openFlowID {
                open(id)
            }
            selectedSection = .flows
        case .devicesTable, .device:
            restoreDevices(place)
        case .dataOverview, .dataTable:
            restoreData(place)
        case .dashboardList:
            selectedSection = .dashboards
            if dashboardRoute != .list {
                showDashboardList()
            }
        case let .dashboard(slug):
            openDashboard(slug)
        case .credentials:
            selectedSection = .credentials
        case let .docs(id):
            docsModel.start()
            docsModel.restore(pageID: id)
            selectedSection = .docs
        case let .settings(pane):
            showSettings(pane: pane.rawValue)
        }
    }

    /// ⌘, and the pinned Settings row (D-34); the health pill passes `"homekit"` (DESIGN §10).
    public func showSettings(pane: String? = nil) {
        settingsPane = pane
        selectedSection = .settings
    }

    /// Switches to Data and opens `request` there ("View history in Data" on a device page, D-85).
    func showData(_ request: DataOpenRequest) {
        pendingDataOpen = request
        selectedSection = .data
    }

    /// The Data overview or a table, reloaded on return.
    private func restoreData(_ place: NavigationPlace) {
        pendingDataOpen = nil
        let data = dataModel
        if data.restore(place) {
            Task { await data.reloadPage() }
        }
        selectedSection = .data
    }

    /// The Devices table (closing the page) or a device page (`DevicesModel.open`, as a row click does).
    private func restoreDevices(_ place: NavigationPlace) {
        let target: DeviceID? = if case let .device(id) = place {
            id
        } else {
            nil
        }
        if let target, let device = devicesModel.devices.first(where: { $0.id == target }) {
            // A device page of another home shows that home first (D-158).
            reveal(home: device.home?.id)
        }
        if devicesModel.openedID != target {
            if let target {
                devicesModel.open(target)
            } else {
                devicesModel.closePage()
            }
        }
        selectedSection = .devices
    }

    /// Whether `place` can still be reopened: its Flow, device, table or dashboard exists. A list that has not loaded
    /// yet knows of nothing gone.
    func isAvailable(_ place: NavigationPlace) -> Bool {
        switch place {
        case let .flow(id):
            guard let id, loadState == .loaded else { return true }
            return flows.contains { $0.id == id }
        case let .device(id):
            return devicesModel.loadState != .loaded || devicesModel.devices.contains { $0.id == id }
        case let .dataTable(target):
            return dataModel.hasTable(target.table)
        case let .dashboard(slug):
            guard let list = dashboardList, list.phase == .loaded else { return true }
            return list.summaries.contains { $0.slug == slug }
        case .devicesTable, .dataOverview, .dashboardList, .credentials, .docs, .settings:
            return true
        }
    }

    /// Back and Forward stand down while a sheet, a confirmation or the ⌘K palette is up (as the device page's keys
    /// do, D-99): the help sheet, the HomeKit sheet, an import or export, the section's own sheets, and any dialog a
    /// view presents from its own state (`navigationBlocker`: the Test action sheet, the Delete Flow confirmation, the
    /// Delete panel alert). The import sheet is up exactly while `pendingImport` or `pendingPaste` is set
    /// (`ImportSlot` presents it from that URL or pasted document and every way it closes clears both).
    var isNavigationBlocked: Bool {
        if palette.request != nil || document?.paletteRequest != nil || palette.isHelpPresented
            || navigationBlocker.isBlocking
        {
            return true
        }
        if showsHomeKitPermission || pendingImport != nil || pendingPaste != nil || showsImportPicker
            || pendingExport != nil || duplicateHomeRequest != nil || pendingDuplicate != nil || showsHomeNoticeReview
        {
            return true
        }
        switch selectedSection {
        case .devices:
            return devicesModel.showsAddDevice || devicesModel.flowDraft != nil || devicesModel.exclusionPrompt != nil
        case .data:
            return dataModel.sheet != nil || dataModel.isImporting || dataModel.pendingExport != nil
        case .dashboards:
            return dashboardList?.sheet != nil || dashboards?.panelEditor != nil
        case .credentials:
            return credentialsModel?.isPresentingSheet == true
        case .flows, .docs, .settings:
            return false
        }
    }

    // MARK: - Words

    /// What a place is called in the arrows' tooltips and spoken labels ("Den Lights", "Device events").
    func title(of place: NavigationPlace) -> String {
        switch place {
        case let .flow(id):
            id.flatMap { flow($0)?.name } ?? AppSection.flows.label
        case .devicesTable:
            AppSection.devices.label
        case let .device(id):
            devicesModel.devices.first { $0.id == id }?.name ?? "Device"
        case .dataOverview:
            AppSection.data.label
        case let .dataTable(target):
            BuiltInTable.title(of: target.table)
        case .dashboardList:
            AppSection.dashboards.label
        case let .dashboard(slug):
            dashboardList?.summaries.first { $0.slug == slug }?.name ?? slug.rawValue
        case .credentials:
            AppSection.credentials.label
        case let .docs(id):
            docsModel.title(of: id)
        case let .settings(pane):
            "\(pane.title) settings"
        }
    }

    /// "Back to Den Lights", or "Back" with nowhere to go (the arrow's spoken label; the tooltip adds the key).
    func navigationLabel(_ direction: NavigationDirection) -> String {
        let (verb, place) = switch direction {
        case .back: ("Back", backPlace)
        case .forward: ("Forward", forwardPlace)
        }
        return place.map { "\(verb) to \(title(of: $0))" } ?? verb
    }
}
