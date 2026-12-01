// AppModel+Homes — the home picker (D-157), what the selected home scopes (D-158), the one-time homes notice (D-161)
// and the entry to "Duplicate to home…" (D-159); ADR 0041 §2, §6, §10. The selection only decides what the window
// shows and where new things go: it never enables, disables or pauses a Flow. The rules are pure in `HomeScope`.

import DeviceKit
import FlowEngine
import FlowServices
import Foundation
import Observation

/// "Duplicate to home…" step 2: copy `flowID` into `home` through the import sheet (D-159).
public struct DuplicateRequest: Sendable, Hashable {
    public var flowID: FlowID
    public var home: HomeID

    public init(flowID: FlowID, home: HomeID) {
        self.flowID = flowID
        self.home = home
    }
}

public extension AppModel {
    // MARK: - Homes and the selection

    /// Every home the runtime knows, in picker order (`HomeScope.sorted`): HomeKit's homes, then the missing ones.
    var homes: [HomeStatus] {
        HomeScope.sorted(observer.status.homes)
    }

    /// The homes HomeKit reports now.
    var liveHomes: [HomeStatus] {
        homes.filter { !$0.isRemoved }
    }

    /// Homes HomeKit no longer reports whose Flows are kept (ADR 0041 open question 5).
    var missingHomes: [HomeStatus] {
        homes.filter(\.isRemoved)
    }

    /// D-157: the picker shows with more than one home.
    var showsHomePicker: Bool {
        HomeScope.showsPicker(observer.status.homes)
    }

    /// The selected home (`HomeScope.selection`); `nil` while no home is known.
    var selectedHomeID: HomeID? {
        HomeScope.selection(local: homeSelection, homes: observer.status.homes)
    }

    var selectedHome: HomeStatus? {
        selectedHomeID.flatMap { id in homes.first { $0.id == id } }
    }

    /// The home the sections show (D-158); `nil` with one home or none, so nothing is filtered.
    var homeScope: HomeID? {
        showsHomePicker ? selectedHomeID : nil
    }

    /// A home's name, `nil` for no home or an unknown one.
    func homeName(_ id: HomeID?) -> String? {
        id.flatMap { id in observer.status.homes.first { $0.id == id }?.name }
    }

    /// The inspector's Flow settings line (D-158): "Home · Beach House", "Home · Beach House (missing)"; `nil`
    /// with one home or none.
    func homeLine(for flow: Flow) -> String? {
        guard showsHomePicker, let name = homeName(flow.homeID) else { return nil }
        return "Home · " + name + (isHomeMissing(flow) ? " (missing)" : "")
    }

    /// Whether `flow`'s home has gone from HomeKit (its row reads "Home missing", open question 5).
    func isHomeMissing(_ flow: Flow) -> Bool {
        guard let home = flow.homeID else { return false }
        return observer.status.homes.first { $0.id == home }?.isRemoved == true
    }

    /// The picker, ⌃⌘1…9 and the palette's "Switch to <home>": shows `home` and remembers it (`homes.selected`).
    func selectHome(_ home: HomeID) {
        guard observer.status.homes.contains(where: { $0.id == home }) else { return }
        homeSelection = home
        let runtime = runtime
        Task { try? await runtime.selectHome(home) }
    }

    /// ⌃⌘<digit> (D-157): the home at that place in the picker.
    func selectHome(digit: Int) {
        guard showsHomePicker, let home = HomeScope.home(forDigit: digit, in: observer.status.homes) else { return }
        selectHome(home)
    }

    /// The home a new or pasted Flow goes to (ADR 0041 §3): the selected one, or the primary while a missing home is
    /// shown.
    var homeForNewFlow: HomeID? {
        HomeScope.homeForNewFlow(selected: selectedHomeID, homes: observer.status.homes)
    }

    /// The other Flows of `flow`'s home: the slugs it must stay unique among, and the Send to Flow targets it can
    /// reach (ADR 0041 §3).
    func sameHomeFlows(as flow: Flow) -> [Flow] {
        currentFlows.filter { $0.id != flow.id && $0.homeID == flow.homeID }
    }

    // MARK: - The one-time notice (D-161)

    /// Re-reads the notice the assignment pass stored; shown only with more than one home.
    func reloadHomeNotice() async {
        let notice = await runtime.homeAssignmentNotice()
        homeNotice = notice
    }

    /// The banner's close button: never shown again.
    func dismissHomeNotice() async {
        homeNotice = nil
        showsHomeNoticeReview = false
        do {
            try await runtime.dismissHomeAssignmentNotice()
        } catch {
            report(error, doing: "dismiss the notice")
        }
    }

    /// Whether the banner shows: a notice is stored and more than one home exists.
    var showsHomeNotice: Bool {
        homeNotice != nil && showsHomePicker
    }

    /// The "Review" list: per home, the Flows whose devices span homes and those whose "any device" narrowed.
    var homeNoticeReview: [HomeNoticeGroup] {
        guard let homeNotice else { return [] }
        return HomeNoticeGroup.groups(notice: homeNotice, flows: flows, homes: homes)
    }

    // MARK: - Duplicate to home (D-159)

    /// The homes a Flow can be duplicated to: every other home HomeKit reports.
    func duplicateTargets(for id: FlowID) -> [HomeStatus] {
        let source = flow(id)?.homeID
        return liveHomes.filter { $0.id != source }
    }

    /// Whether "Duplicate to home…" shows for `id` (hidden with one home).
    func canDuplicateToHome(_ id: FlowID?) -> Bool {
        guard let id, showsHomePicker else { return false }
        return !duplicateTargets(for: id).isEmpty
    }

    /// The context menu / File menu item: opens step 1 (the target-home sheet).
    func requestDuplicateToHome(_ id: FlowID) {
        guard canDuplicateToHome(id) else { return }
        duplicateHomeRequest = id
    }

    /// Step 1's Continue: the import sheet maps the Flow into `home`.
    func continueDuplicate(_ id: FlowID, to home: HomeID) {
        duplicateHomeRequest = nil
        pendingDuplicate = DuplicateRequest(flowID: id, home: home)
    }
}

extension AppModel {
    /// The open dashboard, once loaded, when it is bound to another home: the selection switches to that home first
    /// (D-158), however it was opened (a list row, Back / Forward, the dashboard restored at launch, an import into
    /// another home). An All-homes dashboard changes nothing.
    func revealOpenDashboardHome() {
        guard case let .open(slug) = dashboardRoute, let dashboards, dashboards.document?.dashboard.slug == slug
        else { return }
        reveal(home: dashboards.home)
    }

    /// Shows `home` when something it owns opens (a Flow, a run, a device page, a notification, D-158). No-op with
    /// one home, for a Flow without a home, or when it is already shown.
    func reveal(home: HomeID?) {
        guard let home, showsHomePicker, home != selectedHomeID else { return }
        selectHome(home)
    }

    /// Follows `homeScope`: when the shown home changes, the open Flow and the open device page of another home
    /// close (the first Flow of the new home opens), so the window never shows something under the wrong home.
    func trackHomeScope() {
        withObservationTracking {
            _ = homeScope
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.reconcileHomeScope()
                self?.trackHomeScope()
            }
        }
    }

    func reconcileHomeScope() {
        let scope = homeScope
        devicesModel.homeScope = scope
        dataModel.showsHomeColumn = showsHomePicker
        guard scope != reconciledHomeScope else { return }
        reconciledHomeScope = scope
        // The Dashboards list shows the shown home's dashboards (D-160); it reads the window's selection. An open
        // dashboard bound to another home goes back to the list, as an open Flow of another home closes.
        if let dashboardList {
            Task { await dashboardList.homeSelectionChanged() }
        }
        if case let .open(slug) = dashboardRoute, let dashboards, dashboards.document?.dashboard.slug == slug,
           !HomeScope.contains(dashboards.home, scope: scope)
        {
            showDashboardList()
        }
        guard loadState == .loaded, let open = document?.flow, !HomeScope.contains(open.homeID, scope: scope) else {
            return
        }
        self.open(visibleFlows.first?.id)
    }

    /// Each hub device's home name by device id (the D-161 warning names it).
    static func deviceHomeNames(_ runtime: AppRuntime) async -> [String: String] {
        var names: [String: String] = [:]
        for device in await runtime.deviceHub?.devices() ?? [] {
            if let home = device.home {
                names[device.id.rawValue] = home.name
            }
        }
        return names
    }
}

/// One home's part of the notice's Review list (D-161).
public struct HomeNoticeGroup: Sendable, Hashable, Identifiable {
    public var home: String
    /// Flows whose devices are in several homes.
    public var mixed: [String]
    /// Flows whose "any device" now means this home's devices only.
    public var narrowed: [String]
    /// The home's id: two homes may share a name (ADR 0041 §1), so the name alone cannot identify a group.
    public var homeID: HomeID?

    public var id: String {
        homeID?.rawValue ?? home
    }

    /// Groups the notice's Flows by their home, homes in picker order; Flows that are gone are left out.
    static func groups(notice: HomeAssignmentNotice, flows: [Flow], homes: [HomeStatus]) -> [HomeNoticeGroup] {
        func names(_ ids: [FlowID], in home: HomeID?) -> [String] {
            ids.compactMap { id in flows.first { $0.id == id && $0.homeID == home }?.name }.sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
        }
        return homes.compactMap { home in
            let group = HomeNoticeGroup(
                home: home.name, mixed: names(notice.mixed, in: home.id), narrowed: names(notice.narrowed, in: home.id),
                homeID: home.id
            )
            return group.mixed.isEmpty && group.narrowed.isEmpty ? nil : group
        }
    }
}
