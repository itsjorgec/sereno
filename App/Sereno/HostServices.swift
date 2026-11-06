// HostServices.swift — the App's `HostServices` (ADR 0028 §2): the login item through `SMAppService` (Catalyst
// has it), the menu-bar mode / Dock icon / keep-awake preferences in `UserDefaults` forwarded to the macOSBridge,
// and the bridge's `MacBridgeDelegate` (sleep/wake, sleep-timer changes, status-item menu). The one place that turns
// bridge events
// into runtime calls.

import FlowEngine
import FlowServices
import FlowUI
import Foundation
import os
import ServiceManagement
import UIKit

@MainActor
final class SerenoHostServices: NSObject, HostServices, MacBridgeDelegate {
    private static let logger = Logger(subsystem: "sereno.app", category: "host")

    /// Set by `AppDelegate` at launch, before the first scene; `ContentView` hands it to the shell.
    private(set) static var shared: SerenoHostServices?

    enum Keys {
        static let menuBarMode = "ui.menuBarMode"
        static let showInDock = "ui.showInDock"
        static let keepAwake = "ui.keepAwake"
    }

    private(set) var status = HostStatus() {
        didSet {
            if status != oldValue {
                onStatusChange?(status)
            }
        }
    }

    var onStatusChange: (@MainActor (HostStatus) -> Void)?

    /// Set by each new `AppModel`. A "Settings…" that had to open a new window waits here for the new model.
    var onSettingsRequested: (@MainActor () -> Void)? {
        didSet {
            guard settingsPending, let onSettingsRequested else { return }
            settingsPending = false
            Task { @MainActor in onSettingsRequested() }
        }
    }

    /// Set by each new `AppModel` (D-101): a mouse's back / forward button runs Back / Forward there. The bridge
    /// observes the buttons only while it is set.
    var onNavigationButton: (@MainActor (NavigationDirection) -> Void)? {
        didSet {
            let observed = onNavigationButton != nil
            if observed != (oldValue != nil) {
                bridge?.setNavigationButtonsObserved?(observed)
            }
        }
    }

    /// The runtime the delegate events drive; `nil` in probe/perf launches.
    var runtimeHost: RuntimeHost?

    private let bridge: (any MacBridgeProtocol)?
    private let defaults: UserDefaults
    private var settingsPending = false

    /// Creates the services, publishes them as `shared`, registers as the bridge's delegate and applies the
    /// persisted preferences (status item, activation policy, assertion) — call before any scene exists.
    static func launch(bridge: (any MacBridgeProtocol)?, defaults: UserDefaults = .standard) -> SerenoHostServices {
        let services = SerenoHostServices(bridge: bridge, defaults: defaults)
        shared = services
        // Swift cannot assign an `@objc optional` property through an existential; its ObjC setter can.
        let setDelegate = #selector(setter: MacBridgeProtocol.delegate)
        if let bridge, bridge.responds(to: setDelegate) {
            _ = bridge.perform(setDelegate, with: services)
        }
        services.applyPersistedSettings()
        return services
    }

    private init(bridge: (any MacBridgeProtocol)?, defaults: UserDefaults) {
        self.bridge = bridge
        self.defaults = defaults
        defaults.register(defaults: [Keys.menuBarMode: false, Keys.showInDock: true, Keys.keepAwake: false])
        super.init()
    }

    // MARK: Launch

    private func applyPersistedSettings() {
        var next = status
        next.bridgeLoaded = bridge != nil
        next.loginItem = Self.loginItemStatus()
        next.keepAwakeAvailable = supports(#selector(MacBridgeProtocol.setKeepAwake(_:)))
        next.sleepPolicy = readSleepPolicy()
        let menuBarMode = defaults.bool(forKey: Keys.menuBarMode) && supportsMenuBarMode
        // D-40: the Dock icon may be hidden only while the status item is shown.
        let showInDock = !menuBarMode || defaults.bool(forKey: Keys.showInDock)
        next.menuBarMode = menuBarMode
        next.showInDock = showInDock
        if menuBarMode {
            bridge?.setStatusItemVisible?(true)
        }
        if !showInDock {
            next.showInDock = !(bridge?.setDockIconVisible?(false) ?? false)
        }
        if defaults.bool(forKey: Keys.keepAwake), next.keepAwakeAvailable {
            let held = bridge?.setKeepAwake?(true) ?? false
            next.keepAwake = held
            next.keepAwakeAvailable = held
        }
        status = next
        Self.logger.notice("host settings applied \(Self.describe(next), privacy: .public)")
    }

    // MARK: HostServices

    func refreshLoginItem() {
        status.loginItem = Self.loginItemStatus()
    }

    func setLoginItem(_ enabled: Bool) throws {
        defer { refreshLoginItem() }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        Self.logger.notice("login item \(enabled ? "registered" : "unregistered", privacy: .public)")
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func setMenuBarMode(_ on: Bool) {
        guard supportsMenuBarMode else { return }
        defaults.set(on, forKey: Keys.menuBarMode)
        var next = status
        next.menuBarMode = on
        if on {
            bridge?.setStatusItemVisible?(true)
        } else {
            // D-40: leaving menu-bar mode brings the Dock icon back before the status item goes.
            defaults.set(true, forKey: Keys.showInDock)
            if !status.showInDock {
                _ = bridge?.setDockIconVisible?(true)
            }
            next.showInDock = true
            bridge?.setStatusItemVisible?(false)
        }
        status = next
    }

    func setShowInDock(_ visible: Bool) {
        // D-40: ignored while menu-bar mode is off (the Dock icon is then the only way back to the app).
        guard status.menuBarMode else { return }
        defaults.set(visible, forKey: Keys.showInDock)
        guard let accepted = bridge?.setDockIconVisible?(visible) else { return }
        if accepted {
            status.showInDock = visible
            // Switching to `.accessory` hides the UIKit window on some systems (hands-on, 2026-10-02): bring the
            // scene the user is looking at straight back, so the toggle never costs them the window.
            if !visible {
                activateScene()
            }
        }
    }

    func setKeepAwake(_ on: Bool) {
        defaults.set(on, forKey: Keys.keepAwake)
        guard let held = bridge?.setKeepAwake?(on) else { return }
        var next = status
        next.keepAwake = held
        // "Could create the assertion the last time it was asked": a failed `on` disables the row.
        next.keepAwakeAvailable = on ? held : true
        status = next
    }

    /// D-28 resize cursors through the bridge's `NSCursor` (v3); a bundle without `setCursor` keeps the arrow.
    func setCursor(_ cursor: ResizeCursor?) {
        let name = switch cursor {
        case .columnResize: "resizeLeftRight"
        case .rowResize: "resizeUpDown"
        case nil: "arrow"
        }
        bridge?.setCursor?(name)
    }

    // MARK: MacBridgeDelegate

    func bridgeSystemWillSleep() {
        status.lastSleep = Date()
        Self.logger.notice("system will sleep")
        runtimeHost?.console("host system will sleep")
    }

    func bridgeSystemDidWake() {
        status.lastWake = Date()
        status.sleepPolicy = readSleepPolicy()
        Self.logger.notice("system did wake: runtime wake")
        guard let runtimeHost else { return }
        runtimeHost.console("host system did wake; runtime wake")
        let runtime = runtimeHost.runtime
        Task { await runtime.wake() }
    }

    func bridgeSleepSettingsChanged() {
        let policy = readSleepPolicy()
        status.sleepPolicy = policy
        Self.logger.notice("sleep settings changed: \(Self.describe(policy), privacy: .public)")
    }

    func bridgeNavigationButton(_ direction: String) {
        guard let direction = NavigationDirection(rawValue: direction) else { return }
        onNavigationButton?(direction)
    }

    func bridgeOpenRequested() {
        activateScene()
    }

    func bridgeSettingsRequested() {
        let reused = activateScene()
        if reused, let onSettingsRequested {
            onSettingsRequested()
        } else {
            // A new window builds a new `AppModel`, which sets `onSettingsRequested` (see its `didSet`).
            settingsPending = true
        }
    }

    func bridgeRunFlowRequested(_ flowID: String) {
        guard let runtime = runtimeHost?.runtime, let uuid = UUID(uuidString: flowID) else {
            Self.logger.error("run flow \(flowID, privacy: .public): no runtime or not a Flow id")
            return
        }
        Task {
            do {
                let run = try await runtime.runFlow(flowID: FlowID(uuid: uuid))
                Self.logger.notice("status item ran flow \(flowID, privacy: .public) run=\(run, privacy: .public)")
            } catch {
                Self.logger.error("status item run of \(flowID, privacy: .public) failed: \(error, privacy: .public)")
            }
        }
    }

    /// Stops the runtime (ADR 0026 §6), then exits: `exit(0)` is used because `UIApplication` has no public
    /// terminate, and `NSApplication.terminate` would run `applicationWillTerminate`, which cannot await `stop()`.
    func bridgeQuitRequested() {
        Self.logger.notice("quit requested from the status item")
        let runtimeHost = runtimeHost
        Task {
            await runtimeHost?.stop()
            exit(0)
        }
    }

    // MARK: Helpers

    /// D-61: the bridge's read of the active power source's sleep timer; `nil` with an older bundle or no answer.
    private func readSleepPolicy() -> SleepPolicy? {
        SleepPolicy(bridgeDictionary: bridge?.sleepSettings?())
    }

    private var supportsMenuBarMode: Bool {
        supports(#selector(MacBridgeProtocol.setStatusItemVisible(_:)))
    }

    private func supports(_ selector: Selector) -> Bool {
        bridge?.responds(to: selector) ?? false
    }

    /// Reactivates the existing window scene when there is one, else asks for a new one; then brings the app
    /// forward. Returns whether an existing scene was reused.
    @discardableResult
    private func activateScene() -> Bool {
        let existing = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene }
        let request = existing.map { UISceneSessionActivationRequest(session: $0.session) }
            ?? UISceneSessionActivationRequest()
        UIApplication.shared.activateSceneSession(for: request) { error in
            Self.logger.error("scene activation failed: \(error, privacy: .public)")
        }
        bridge?.activate?()
        Self.logger.notice("open requested reused=\(existing != nil, privacy: .public)")
        return existing != nil
    }

    private static func loginItemStatus() -> LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        case .notRegistered: .notRegistered
        @unknown default: .unsupported
        }
    }

    static func describe(_ status: HostStatus) -> String {
        "bridge=\(status.bridgeLoaded) login=\(status.loginItem.rawValue) menuBar=\(status.menuBarMode) "
            + "dock=\(status.showInDock) keepAwake=\(status.keepAwake) keepAwakeAvailable=\(status.keepAwakeAvailable) "
            + "sleep=\(describe(status.sleepPolicy))"
    }

    static func describe(_ policy: SleepPolicy?) -> String {
        guard let policy else { return "unread" }
        return "\(policy.source.rawValue)/\(policy.sleepMinutes)min/disabled=\(policy.sleepDisabled)"
    }
}
