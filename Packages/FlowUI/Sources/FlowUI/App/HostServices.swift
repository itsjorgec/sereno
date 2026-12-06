// HostServices — the seam between FlowUI and the macOS-only services the App target owns (ADR 0028): the login
// item (`SMAppService`), menu-bar mode and the Dock icon (the macOSBridge status item and activation policy), the
// keep-awake power assertion, the sleep/wake evidence the bridge reports, the D-28 resize cursors and a mouse's
// back / forward buttons (D-101), the Touch ID confirmation of sensitive actions (ADR 0038) and the owner
// authentication that approves a Run Command script (ADR 0042 §7). FlowUI never
// imports AppKit, ServiceManagement or LocalAuthentication (ADR 0016); Settings › General and the sleep banner read
// `AppModel.hostStatus` and call the
// setters. `NoHostServices` is what previews and `swift test` get.

import FlowEngine
import Foundation

/// The login item's state, as `SMAppService.Status` reports it (ADR 0028 §2).
public enum LoginItemStatus: String, Sendable, Hashable {
    /// No host services (previews, tests) or an OS without `SMAppService`.
    case unsupported
    case notRegistered
    case enabled
    /// Registered, but the user must approve it in System Settings › General › Login Items.
    case requiresApproval
    /// The registration points at an app that no longer exists at that path (a rebuilt `DerivedData` app).
    case notFound
}

/// The power source the Mac is drawing from when the sleep policy was read (ADR 0028 §5, D-61).
public enum PowerSource: String, Sendable, Hashable {
    case ac
    case battery
    case ups
    case unknown
}

/// The active power source's idle-sleep setting, as the macOSBridge read it from the power-management
/// preferences (ADR 0028 §5, D-61). Read-only and best-effort: `HostStatus.sleepPolicy` is `nil` whenever the bridge
/// could not read it, and the UI then falls back to the 7c wording.
public struct SleepPolicy: Sendable, Hashable {
    public var source: PowerSource
    /// The "System Sleep Timer" in minutes; `0` means the Mac never idle-sleeps on this source.
    public var sleepMinutes: Int
    /// `SleepDisabled` (`pmset disablesleep`): no sleep at all, lid included.
    public var sleepDisabled: Bool

    public init(source: PowerSource, sleepMinutes: Int, sleepDisabled: Bool = false) {
        self.source = source
        self.sleepMinutes = sleepMinutes
        self.sleepDisabled = sleepDisabled
    }

    /// The Mac will not idle-sleep on the active source, so Flows keep running with the display off.
    public var idleSleepPrevented: Bool {
        sleepDisabled || sleepMinutes == 0
    }

    /// Parses the bridge's `sleepSettings()` dictionary (`"source"`, `"sleepMinutes"`, `"sleepDisabled"`); `nil`
    /// when it is absent or has no sleep timer.
    public init?(bridgeDictionary dictionary: [String: Any]?) {
        guard let dictionary, let minutes = (dictionary["sleepMinutes"] as? NSNumber)?.intValue else { return nil }
        let source = (dictionary["source"] as? String).flatMap(PowerSource.init(rawValue:)) ?? .unknown
        let disabled = (dictionary["sleepDisabled"] as? NSNumber)?.boolValue ?? false
        self.init(source: source, sleepMinutes: max(0, minutes), sleepDisabled: disabled)
    }
}

/// Whether sensitive actions wait for Touch ID or the account password (ADR 0038 §3, D-133).
public enum SensitiveConfirmation: String, Sendable, Hashable {
    /// The Mac cannot evaluate the device-owner policy, or there is no host (previews, tests): the switch is
    /// hidden and the gestures proceed as before.
    case unavailable
    /// The user turned the setting off.
    case off
    /// The default whenever the policy can be evaluated.
    case on
}

/// What the host knows about itself; a value so the UI can diff it (ADR 0028 §1).
public struct HostStatus: Sendable, Hashable {
    /// `macOSBridge.bundle` loaded; without it menu-bar mode, the Dock toggle and keep-awake are unavailable.
    public var bridgeLoaded = false
    public var loginItem: LoginItemStatus = .unsupported
    /// A status item is shown and the process keeps running with the window closed.
    public var menuBarMode = false
    public var showInDock = true
    /// "Keep this Mac awake while Sereno runs" (D-42).
    public var keepAwake = false
    /// The bridge could create the power assertion the last time it was asked.
    public var keepAwakeAvailable = false
    /// The last `NSWorkspace.willSleepNotification` the bridge saw, for the banner's evidence line (D-42).
    public var lastSleep: Date?
    /// The last `NSWorkspace.didWakeNotification`; `AppRuntime.wake()` ran for it.
    public var lastWake: Date?
    /// The active power source's sleep timer (D-61); `nil` without the bridge or when IOKit refused.
    public var sleepPolicy: SleepPolicy?
    /// "Confirm sensitive actions with Touch ID" (ADR 0038 §3, D-133); `unavailable` without a host.
    public var sensitiveConfirmation: SensitiveConfirmation = .unavailable

    public init(
        bridgeLoaded: Bool = false,
        loginItem: LoginItemStatus = .unsupported,
        menuBarMode: Bool = false,
        showInDock: Bool = true,
        keepAwake: Bool = false,
        keepAwakeAvailable: Bool = false,
        lastSleep: Date? = nil,
        lastWake: Date? = nil,
        sleepPolicy: SleepPolicy? = nil,
        sensitiveConfirmation: SensitiveConfirmation = .unavailable
    ) {
        self.bridgeLoaded = bridgeLoaded
        self.loginItem = loginItem
        self.menuBarMode = menuBarMode
        self.showInDock = showInDock
        self.keepAwake = keepAwake
        self.keepAwakeAvailable = keepAwakeAvailable
        self.lastSleep = lastSleep
        self.lastWake = lastWake
        self.sleepPolicy = sleepPolicy
        self.sensitiveConfirmation = sensitiveConfirmation
    }
}

/// A resize cursor the shell asks the host for (D-28, DESIGN §2.2); `nil` in `setCursor` means the arrow.
public enum ResizeCursor: Sendable, Hashable {
    /// `col-resize`: a column boundary (`ResizeHandle(.vertical, …)`).
    case columnResize
    /// `row-resize`: a row boundary (`ResizeHandle(.horizontal, …)`).
    case rowResize
}

/// Back or Forward (D-101): the toolbar arrows, ⌘[ / ⌘], View › Back / Forward and a mouse's side buttons.
public enum NavigationDirection: String, Sendable, Hashable {
    case back
    case forward
}

/// The host's side of ADR 0028: the App target implements it over `SMAppService`, `UserDefaults` and the bridge.
/// Every setter is best-effort and reports the outcome through `status` / `onStatusChange`, never by throwing,
/// except the login item, whose `SMAppService` error message the row shows.
@MainActor
public protocol HostServices: AnyObject {
    var status: HostStatus { get }
    /// Called on the main actor after every change (a setter, a sleep, a wake, a login-item refresh).
    var onStatusChange: (@MainActor (HostStatus) -> Void)? { get set }
    /// The status-item menu's "Settings…" (D-41): the shell shows Settings in the window it just reopened.
    var onSettingsRequested: (@MainActor () -> Void)? { get set }
    /// A mouse's back or forward side button was pressed (D-101; the bridge's `NSEvent` monitor, which UIKit cannot
    /// replace). The host observes the buttons only while this is set.
    var onNavigationButton: (@MainActor (NavigationDirection) -> Void)? { get set }
    /// A plain click on an approval notification (D-148): the shell opens the Flow with that waiting run selected.
    var onRunRequested: (@MainActor (FlowID, RunID) -> Void)? { get set }

    /// Re-reads the login item's state (Settings › General appearing).
    func refreshLoginItem()
    /// Registers or unregisters the app as a login item (`SMAppService.mainApp`).
    func setLoginItem(_ enabled: Bool) throws
    /// System Settings › General › Login Items (`SMAppService.openSystemSettingsLoginItems()`).
    func openLoginItemsSettings()
    /// Shows or hides the status item; off also restores the Dock icon (D-40).
    func setMenuBarMode(_ on: Bool)
    /// Hides or shows the Dock icon; ignored while menu-bar mode is off (D-40).
    func setShowInDock(_ visible: Bool)
    /// Holds or releases the keep-awake power assertion (D-42).
    func setKeepAwake(_ on: Bool)
    /// Shows a resize cursor, or the arrow for `nil` (D-28). Catalyst needs the bridge's `NSCursor` for this;
    /// called on every hover move while a handle is active, so it must be cheap.
    func setCursor(_ cursor: ResizeCursor?)
    /// Turns "Confirm sensitive actions with Touch ID" on or off (`ui.confirmSensitiveActions`, ADR 0038 §3); ignored
    /// while the status is `unavailable`. Turning it off is itself confirmed, by `AppModel`, before this is called.
    func setConfirmSensitiveActions(_ on: Bool)
    /// Re-reads whether the Mac can evaluate the device-owner policy (Settings › General appearing, ADR 0038 §3).
    func refreshSensitiveConfirmation()
    /// Shows the system's Touch ID / password dialog with `reason` after "Sereno is trying to" and returns whether
    /// the owner confirmed; every failure (cancel, fallback declined, lockout) is `false` (ADR 0038 §4). Only
    /// `AppModel.confirmSensitive(_:)` calls it, and only while the status is `on`.
    func confirmSensitiveAction(reason: String) async -> Bool
    /// Approving a Run Command script (ADR 0042 §7, D-165): **always** shows the system's Touch ID / password dialog
    /// (`LAContext.evaluatePolicy(.deviceOwnerAuthentication)`), whatever "Confirm sensitive actions with Touch ID"
    /// says, and returns whether the owner confirmed; every failure is `false`. `reason` follows "Sereno is trying
    /// to" ("approve the script “ookla_speedtest” so Flows can run it") and is never logged. Approve… is disabled
    /// while `status.sensitiveConfirmation` is `unavailable` (the policy cannot be evaluated, D-164).
    func authenticateOwner(reason: String) async -> Bool
}

public extension HostServices {
    /// Additive like the bridge (ADR 0028 §3): a host that predates resize cursors keeps the arrow.
    func setCursor(_: ResizeCursor?) {}

    /// Additive (ADR 0038 §4): a host without Touch ID confirmation keeps `unavailable` and never prompts.
    func setConfirmSensitiveActions(_: Bool) {}

    func refreshSensitiveConfirmation() {}

    func confirmSensitiveAction(reason _: String) async -> Bool {
        true
    }

    /// Additive (ADR 0042 §7): a host that cannot authenticate the owner never approves a script.
    func authenticateOwner(reason _: String) async -> Bool {
        false
    }

    /// Additive (ADR 0028 §3): a host without the bridge's button monitor never calls it.
    var onNavigationButton: (@MainActor (NavigationDirection) -> Void)? {
        get { nil }
        set {} // swiftlint:disable:this unused_setter_value
    }

    /// Additive (D-148): a host without approval notifications never asks for a run.
    var onRunRequested: (@MainActor (FlowID, RunID) -> Void)? {
        get { nil }
        set {} // swiftlint:disable:this unused_setter_value
    }
}

/// Everything unsupported: previews, `swift test`, and a build without the App target.
@MainActor
public final class NoHostServices: HostServices {
    public private(set) var status = HostStatus()
    public var onStatusChange: (@MainActor (HostStatus) -> Void)?
    public var onSettingsRequested: (@MainActor () -> Void)?
    public var onNavigationButton: (@MainActor (NavigationDirection) -> Void)?
    public var onRunRequested: (@MainActor (FlowID, RunID) -> Void)?

    public init() {}

    public func refreshLoginItem() {}
    public func setLoginItem(_: Bool) throws {}
    public func openLoginItemsSettings() {}
    public func setMenuBarMode(_: Bool) {}
    public func setShowInDock(_: Bool) {}
    public func setKeepAwake(_: Bool) {}
    public func setCursor(_: ResizeCursor?) {}
}
