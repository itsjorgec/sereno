// APP_NAMEApp.swift — Mac Catalyst entry point (PRD §5.1, ADR 0001).
//
// Phase 1 skeleton: bring up a window, load the AppKit bridge, and record enough
// launch facts to prove the two platform constraints that matter — that we run
// with the `.mac` idiom, and that macOSBridge.bundle loads inside this process.

import FlowUI
import HomeKitAdapter
import Observation
import os
import SwiftUI
import UIKit

@main
// APP_NAME is the literal product-name placeholder this repository ships with
// (see README); SwiftLint's type_name rule rejects the underscore it contains.
// swiftlint:disable:next type_name
struct APP_NAMEApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

// MARK: - Launch diagnostics

/// Facts collected during launch and shown by `ContentView`.
///
/// `idiom` is the runtime proof of PRD §3 C1: the app must run as
/// `UIUserInterfaceIdiom.mac` ("Optimize Interface for Mac"), not as a scaled
/// iPad app. `catalystInterface` reads the same fact back out of the built
/// Info.plist, so a mismatch between build setting and runtime is visible.
@Observable
@MainActor
final class LaunchDiagnostics {
    static let shared = LaunchDiagnostics()

    var idiom = "unknown"
    var bridgeLoaded = false
    var bridgeVersion: String?
    var catalystInterface = "unknown"

    private init() {}

    func captureEnvironment() {
        idiom = UIDevice.current.userInterfaceIdiom == .mac ? "mac" : "pad"
        catalystInterface = Self.describeDeviceFamilies()
    }

    /// TARGETED_DEVICE_FAMILY, as Xcode wrote it into the built Info.plist.
    /// Family 6 is the Mac idiom; 2 is the iPad idiom Catalyst scales from.
    private static func describeDeviceFamilies() -> String {
        let families = Bundle.main.object(forInfoDictionaryKey: "UIDeviceFamily") as? [Int] ?? []
        guard families.isEmpty == false else {
            return "unknown (no UIDeviceFamily key)"
        }
        let list = families.map(String.init).joined(separator: ",")
        let label = families.contains(6) ? "Optimize for Mac" : "Scale to match iPad"
        return "\(label) (UIDeviceFamily \(list))"
    }
}

// MARK: - App delegate

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private static let logger = Logger(subsystem: "appname.app", category: "launch")

    /// Held for the process lifetime: Phase 1 step 7 gives the bridge an
    /// NSStatusItem, which must outlive this method.
    private var bridge: (any MacBridgeProtocol)?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let diagnostics = LaunchDiagnostics.shared
        diagnostics.captureEnvironment()
        loadBridge(into: diagnostics)
        let summary = "idiom=\(diagnostics.idiom) interface=\(diagnostics.catalystInterface) "
            + "bridgeLoaded=\(diagnostics.bridgeLoaded)"
        Self.logger.notice("launch \(summary, privacy: .public)")
        return true
    }

    /// Loads APP_NAME.app/Contents/PlugIns/macOSBridge.bundle and calls
    /// `install()` on its principal class. Every failure is logged and survivable:
    /// the bridge is an enhancement, not a dependency (PRD §3 C1).
    private func loadBridge(into diagnostics: LaunchDiagnostics) {
        guard let pluginsURL = Bundle.main.builtInPlugInsURL else {
            Self.logger.error("macOSBridge: no builtInPlugInsURL in the app bundle")
            return
        }
        let bundleURL = pluginsURL.appendingPathComponent("macOSBridge.bundle")
        guard let bundle = Bundle(url: bundleURL) else {
            Self.logger.error("macOSBridge: no bundle at \(bundleURL.path, privacy: .public)")
            return
        }
        guard bundle.load() else {
            Self.logger.error("macOSBridge: bundle.load() failed for \(bundleURL.path, privacy: .public)")
            return
        }
        guard let bridgeType = bundle.principalClass as? any MacBridgeProtocol.Type else {
            Self.logger.error("macOSBridge: principal class does not conform to MacBridgeProtocol")
            return
        }
        let bridge = bridgeType.init()
        bridge.install()
        self.bridge = bridge
        diagnostics.bridgeLoaded = true
        diagnostics.bridgeVersion = bridge.bridgeVersion
    }
}
