// MacBridge.swift — the AppKit half of Sereno.
//
// Built for plain macOS (not Catalyst), packaged as macOSBridge.bundle, copied
// into Sereno.app/Contents/PlugIns, and loaded at runtime by AppDelegate.
// Catalyst cannot reach AppKit directly; this bundle can, because it is a real
// macOS binary running inside the same process (PRD §3 C1, ADR 0001).
//
// Slice 7 (ADR 0028) implements the optional members: the status item (StatusItemController.swift), the Dock
// icon through the activation policy, the keep-awake assertion and the sleep/wake observers
// (PowerObserver.swift); slice 7c adds the resize cursors (CursorController.swift) and 7d.7 the sleep-timer read
// (SleepSettingsReader.swift); D-101 the mouse's back / forward buttons (MouseButtonObserver.swift); D-126 the
// window frame autosave and full screen (WindowFrameController.swift); ADR 0042 the user scripts folder and
// Run Command (ScriptsFolder.swift, bridge v6). The host owns every decision; this class
// only executes it and reports back.

import AppKit
import Foundation
import os

@objc(MacBridge)
@MainActor
public final class MacBridge: NSObject, MacBridgeProtocol {
    private static let logger = Logger(subsystem: "sereno.macosbridge", category: "bridge")

    /// Number of top-level items in the host process's AppKit main menu when
    /// `install()` ran. Expect 0: at `didFinishLaunchingWithOptions` time UIKit
    /// has not built the Catalyst menu bar yet. It is recorded anyway because
    /// reaching `NSApplication.shared` at all is the thing being proven — this
    /// is AppKit code executing inside a Catalyst process.
    public private(set) var mainMenuItemCount = 0

    private let statusItem = StatusItemController()
    private let power = PowerObserver()
    private let cursor = CursorController()
    private let mouseButtons = MouseButtonObserver()
    private let windowFrame = WindowFrameController()
    /// ADR 0042 (v6): the user scripts folder; its members are in ScriptsFolder.swift.
    let scriptsFolder = ScriptsFolder()

    /// Weak, as the protocol documents: the host owns the bridge, not the other way round.
    public weak var delegate: (any MacBridgeDelegate)? {
        didSet {
            statusItem.delegate = delegate
            power.delegate = delegate
            mouseButtons.delegate = delegate
            windowFrame.delegate = delegate
        }
    }

    public var bridgeVersion: String {
        let bundle = Bundle(for: MacBridge.self)
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(short) (\(build))"
    }

    override public init() {
        super.init()
    }

    public func install() {
        mainMenuItemCount = NSApplication.shared.mainMenu?.items.count ?? 0
        power.start()
        let summary = "version=\(bridgeVersion) mainMenuItems=\(mainMenuItemCount)"
        Self.logger.notice("macOSBridge installed \(summary, privacy: .public)")
    }

    // MARK: Slice 7 (ADR 0028)

    public func setStatusItemVisible(_ visible: Bool) {
        statusItem.setVisible(visible)
    }

    public func setDockIconVisible(_ visible: Bool) -> Bool {
        let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        let accepted = NSApplication.shared.setActivationPolicy(policy)
        let current = NSApplication.shared.activationPolicy().rawValue
        let line = "\(visible ? "regular" : "accessory") accepted=\(accepted) now=\(current)"
        Self.logger.notice("activation policy \(line, privacy: .public)")
        if visible, accepted {
            NSApplication.shared.activate()
        }
        return accepted
    }

    public func setKeepAwake(_ on: Bool) -> Bool {
        power.setKeepAwake(on)
    }

    public func setStatusSummary(_ text: String, state: String) {
        statusItem.setSummary(text, state: state)
    }

    public func setRunnableFlows(_ flows: [[String: String]]) {
        statusItem.setFlows(flows)
    }

    public func activate() {
        NSApplication.shared.activate()
    }

    // MARK: Slice 7c (v3)

    public func setCursor(_ name: String) {
        cursor.set(name)
    }

    /// D-61: the active power source's sleep timer (PowerObserver / SleepSettingsReader).
    public func sleepSettings() -> [String: Any]? {
        power.sleepSettings()
    }

    // MARK: D-101 (v4)

    public func setNavigationButtonsObserved(_ on: Bool) {
        mouseButtons.setObserving(on)
    }

    // MARK: D-126 (v5)

    public func restoreWindowFrame(_ autosaveName: String, fullScreen: Bool) -> Bool {
        windowFrame.restore(autosaveName, fullScreen: fullScreen)
    }
}
