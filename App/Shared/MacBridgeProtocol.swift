// MacBridgeProtocol.swift — the contract between the Catalyst app and the AppKit bundle.
//
// This file is compiled into BOTH targets (App/Shared is a source path of each).
// The Catalyst app never links macOSBridge: it loads the bundle from
// Contents/PlugIns at launch and talks to its principal class through this
// `@objc` protocol, because the Objective-C runtime is the only thing that can
// carry a type across a dynamically loaded bundle boundary (PRD §3 C1, ADR 0001).
//
// Everything here is main-actor isolated: the bridge exists to touch AppKit.
//
// Versioning (ADR 0028 §3): the slice-1 members (`init`, `install`, `bridgeVersion`) are required; everything
// slice 7 added (v2) and slice 7c added (v3, `setCursor`; 7d.7 `sleepSettings` and the delegate's
// `bridgeSleepSettingsChanged`) and D-101 added (v4, `setNavigationButtonsObserved` and the delegate's
// `bridgeNavigationButton`) and D-126 added (v5, `restoreWindowFrame` and the delegate's
// `bridgeWindowFullScreenChanged`) is `@objc optional`, so an older bundle still loads and the host calls
// `bridge.member?(…)`.
// Values crossing the boundary are Foundation types only (String, Bool, Int, [String: Any], [[String: String]]).

import Foundation

/// What the bridge tells the host (ADR 0028 §3–4). Implemented by the App's `RuntimeHost`/`HostServices`.
@MainActor
@objc(MacBridgeDelegate) public protocol MacBridgeDelegate: NSObjectProtocol {
    /// `NSWorkspace.willSleepNotification`.
    func bridgeSystemWillSleep()
    /// `NSWorkspace.didWakeNotification` — the host calls `AppRuntime.wake()`.
    func bridgeSystemDidWake()
    /// Status-item menu "Open Sereno" (or a click on the item when the window is closed): the host activates a scene.
    func bridgeOpenRequested()
    /// Status-item menu "Settings…".
    func bridgeSettingsRequested()
    /// Status-item menu "Run Flow ▸ <name>"; `flowID` is the id string the host passed in `setRunnableFlows`.
    func bridgeRunFlowRequested(_ flowID: String)
    /// Status-item menu "Quit Sereno": the host stops the runtime and terminates.
    func bridgeQuitRequested()

    // MARK: 7d.7 (v3) — optional

    /// The active power source or its sleep timer changed (D-61); the host re-reads `sleepSettings()`.
    @objc optional func bridgeSleepSettingsChanged()

    // MARK: D-101 (v4) — optional

    /// A mouse's side button was pressed while the observer is on (`setNavigationButtonsObserved(true)`):
    /// `"back"` (AppKit button 3) or `"forward"` (button 4). The host has one callback slot, set by the newest
    /// window's model (`HostServices.onNavigationButton`), so Back / Forward run in that window, not necessarily the
    /// key window.
    @objc optional func bridgeNavigationButton(_ direction: String)

    // MARK: D-126 (v5) — optional

    /// The window that `restoreWindowFrame(_:fullScreen:)` adopted entered (`true`) or left (`false`) full screen;
    /// the host keeps the flag for the next launch. Closing the window reports nothing.
    @objc optional func bridgeWindowFullScreenChanged(_ fullScreen: Bool)
}

/// Implemented by `MacBridge`, the principal class of macOSBridge.bundle.
///
/// The explicit `@objc(MacBridgeProtocol)` name is load-bearing. Both targets
/// compile this file, so without it Swift would register two differently
/// mangled Objective-C protocols (`_TtP8Sereno17MacBridgeProtocol_` and
/// `_TtP11macOSBridge17MacBridgeProtocol_`), the runtime conformance check in
/// `AppDelegate.loadBridge` would compare those two names, and the bridge would
/// silently fail to load. Pinning one name makes both copies the same protocol.
@MainActor
@objc(MacBridgeProtocol) public protocol MacBridgeProtocol: NSObjectProtocol {
    /// Required so the host app can instantiate the bundle's principal class,
    /// which it only ever sees as `AnyClass`.
    init()

    /// Called once, immediately after the bundle loads.
    func install()

    /// Version of the loaded bundle, surfaced in the launch diagnostics panel.
    var bridgeVersion: String { get }

    // MARK: Slice 7 (ADR 0028) — all optional

    /// Receives sleep/wake and status-item events. Set by the host right after `install()`; weak in the bundle.
    @objc optional var delegate: (any MacBridgeDelegate)? { get set }

    /// Shows or hides the `NSStatusItem` (menu-bar mode, D-41).
    @objc optional func setStatusItemVisible(_ visible: Bool)

    /// `NSApplication.setActivationPolicy(.regular / .accessory)`; the host guarantees the status item is visible
    /// whenever the Dock icon is hidden (D-40). Returns whether the policy change was accepted.
    @objc optional func setDockIconVisible(_ visible: Bool) -> Bool

    /// Holds or releases a `kIOPMAssertionTypePreventUserIdleSystemSleep` assertion (D-42). Returns whether the
    /// assertion is held after the call.
    @objc optional func setKeepAwake(_ on: Bool) -> Bool

    /// The status-item menu's first line ("Running · 5 Flows enabled · last run 2 min ago") and its icon state:
    /// `"ok"`, `"warning"` (reconnecting) or `"danger"` (not authorized / failed) (D-41).
    @objc optional func setStatusSummary(_ text: String, state: String)

    /// The "Run Flow ▸" submenu: one dictionary per enabled Flow with `"id"` and `"name"` (D-41).
    @objc optional func setRunnableFlows(_ flows: [[String: String]])

    /// Brings the app to the front (`NSApplication.activate`) after the host activated a scene.
    @objc optional func activate()

    // MARK: Slice 7c (v3) — optional

    /// Sets the AppKit cursor (D-28 resize handles; Catalyst has no resize cursor through UIKit). Names:
    /// - `"arrow"` — the default arrow (the host sends it when the hover and the drag end);
    /// - `"resizeLeftRight"` — a column boundary (`col-resize`, `NSCursor.columnResize`);
    /// - `"resizeUpDown"` — a row boundary (`row-resize`, `NSCursor.rowResize`).
    /// Unknown names show the arrow. UIKit resets the cursor on pointer movement, so the host re-sends the name on
    /// every hover move; the bundle skips the call when that cursor is already showing.
    @objc optional func setCursor(_ name: String)

    /// The active power source's idle-sleep setting (D-61, ADR 0028 §5), read-only and best-effort:
    /// `["source": "ac" | "battery" | "ups" | "unknown", "sleepMinutes": Int (0 = never), "sleepDisabled": Bool]`,
    /// or `nil` when IOKit has no answer. Changes arrive as `MacBridgeDelegate.bridgeSleepSettingsChanged`.
    @objc optional func sleepSettings() -> [String: Any]?

    // MARK: D-101 (v4) — optional

    /// Starts (`true`) or stops observing a mouse's back and forward side buttons, which UIKit on Catalyst never
    /// delivers: an `NSEvent` local monitor for `.otherMouseDown` that reacts to button numbers 3 and 4 only and
    /// returns every other event untouched. Presses arrive as `MacBridgeDelegate.bridgeNavigationButton(_:)`.
    @objc optional func setNavigationButtonsObserved(_ on: Bool)

    // MARK: D-126 (v5) — optional

    /// Puts the app's document window (the visible, titled, top-level `NSWindow` behind the scene: the key window,
    /// else the main window, else the only one) back at the frame AppKit saved under `autosaveName`, then keeps
    /// saving it there (`setFrameUsingName` + `setFrameAutosaveName`); with no saved frame the window keeps its size.
    /// `fullScreen` enters full screen after the frame is restored. Returns `false` while no window can be told
    /// apart (the host retries), `true` once a visible window holds the name. Full-screen changes of that window
    /// arrive as `MacBridgeDelegate.bridgeWindowFullScreenChanged(_:)`.
    @objc optional func restoreWindowFrame(_ autosaveName: String, fullScreen: Bool) -> Bool
}
