// DevicesModel+Page — the device page's routing (D-85): which device's page replaces the table, "N of M" and
// previous / next in the table's current filter and sort order, the capability a reading click focuses (D-81), and
// the return to the table, which keeps its search, filters, sort, selection and scroll position (the table stays in
// the view hierarchy, hidden, while a page is open). Plain state on the model, not a navigation stack.

import DeviceKit
import FlowServices
import Foundation

extension DevicesModel {
    /// The runtime-backed model `AppModel` keeps for the window's life (D-101), built from the parts `init(appModel:)`
    /// reads, so `AppModel` can make it before it is fully initialised.
    static func live(
        runtime: AppRuntime, observer: RuntimeObserver, defaults: UserDefaults, clock: @escaping @MainActor () -> Date
    ) -> DevicesModel {
        DevicesModel(
            hubProvider: { await runtime.deviceHub },
            isRunning: { await runtime.status.state == .running },
            wake: { await runtime.wake() },
            status: { [observer] in observer.status },
            defaults: defaults,
            clock: clock,
            deviceLog: .runtime(runtime)
        )
    }
}

public extension DevicesModel {
    /// The device whose page is open, as last reported.
    var openedDevice: Device? {
        openedID.flatMap { id in devices.first { $0.id == id } }
    }

    /// The previous / next order: the table's rows as shown, searched, filtered and sorted (D-85).
    var pageOrder: [DeviceID] {
        let groups = visibleGroups
        return DevicePageNavigation.order(main: groups.main, other: groups.other)
    }

    /// "12 of 67": the open device's place in `pageOrder`; `nil` when no page is open or the device has left the
    /// current filter (the page stays open; previous and next are then off).
    var pagePosition: (index: Int, count: Int)? {
        openedID.flatMap { DevicePageNavigation.position(of: $0, in: pageOrder) }
    }

    var previousDeviceID: DeviceID? {
        openedID.flatMap { DevicePageNavigation.neighbour(of: $0, in: pageOrder, step: -1) }
    }

    var nextDeviceID: DeviceID? {
        openedID.flatMap { DevicePageNavigation.neighbour(of: $0, in: pageOrder, step: 1) }
    }

    /// Opens `id`'s page in place of the table and selects its row. With `capability` (a reading clicked in the
    /// table) the page scrolls to that row and highlights it briefly; without, it opens at the top.
    func open(_ id: DeviceID, focusing capability: Capability? = nil) {
        guard let device = devices.first(where: { $0.id == id }) else { return }
        selectedID = id
        openedID = id
        openedName = device.name
        focusTokens += 1
        pageFocus = capability.flatMap { device.capabilities.contains($0) ? $0 : nil }
            .map { DevicePageFocus(capability: $0, token: focusTokens) }
        refreshPageLog()
    }

    /// Back to the table ("Devices" crumb, Esc): exactly as it was left, with the row of the last device viewed
    /// still selected.
    func closePage() {
        openedID = nil
        pageFocus = nil
        exclusionPrompt = nil
        refreshPageLog()
    }

    func showPreviousDevice() {
        if let previousDeviceID {
            open(previousDeviceID)
        }
    }

    func showNextDevice() {
        if let nextDeviceID {
            open(nextDeviceID)
        }
    }

    /// The highlight has run its course; a newer focus request is left alone.
    internal func endPageFocus(_ focus: DevicePageFocus) {
        if pageFocus == focus {
            pageFocus = nil
        }
    }

    /// Why HomeKit cannot take a manual write right now (it has not connected yet, is reconnecting, or has no
    /// access); `nil` while connected, or when no state is reported (previews, tests). The page then shows the last
    /// known values with the controls off.
    var homeKitOffReason: String? {
        switch backendState {
        case nil, .connected:
            nil
        case .connecting, .reconnecting:
            "HomeKit is connecting. The values below are the last ones Sereno has; the controls come back when it is "
                + "connected."
        case .disconnected:
            "HomeKit is not connected. The values below are the last ones Sereno has, and the controls are off."
        case .notAuthorized:
            "Sereno has no access to HomeKit. Allow it in System Settings › Privacy & Security › HomeKit."
        }
    }

    /// The open page's device left the Home (or a re-sync no longer lists it): back to the table with a notice.
    internal func reconcilePage() {
        guard let openedID else { return }
        if let device = devices.first(where: { $0.id == openedID }) {
            openedName = device.name
            return
        }
        closePage()
        notice = openedName.isEmpty
            ? "The device is no longer in this Home." : "\(openedName) is no longer in this Home."
    }
}
