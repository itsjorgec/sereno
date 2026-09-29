// MacBridge.swift — the AppKit half of APP_NAME.
//
// Built for plain macOS (not Catalyst), packaged as macOSBridge.bundle, copied
// into APP_NAME.app/Contents/PlugIns, and loaded at runtime by AppDelegate.
// Catalyst cannot reach AppKit directly; this bundle can, because it is a real
// macOS binary running inside the same process (PRD §3 C1, ADR 0001).
//
// Phase 1 step 7 adds the NSStatusItem menu-bar mode here. Today the class only
// proves the load path works end to end.

import AppKit
import Foundation
import os

@objc(MacBridge)
@MainActor
public final class MacBridge: NSObject, MacBridgeProtocol {
    private static let logger = Logger(subsystem: "appname.macosbridge", category: "bridge")

    /// Number of top-level items in the host process's AppKit main menu when
    /// `install()` ran. Expect 0: at `didFinishLaunchingWithOptions` time UIKit
    /// has not built the Catalyst menu bar yet. It is recorded anyway because
    /// reaching `NSApplication.shared` at all is the thing being proven — this
    /// is AppKit code executing inside a Catalyst process.
    public private(set) var mainMenuItemCount = 0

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
        let summary = "version=\(bridgeVersion) mainMenuItems=\(mainMenuItemCount)"
        Self.logger.notice("macOSBridge installed \(summary, privacy: .public)")
    }
}
