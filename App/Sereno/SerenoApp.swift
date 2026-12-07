// SerenoApp.swift — Mac Catalyst entry point (PRD §5.1, ADR 0001).
//
// Phase 1 skeleton: bring up a window, load the AppKit bridge, and record enough
// launch facts to prove the two platform constraints that matter — that we run
// with the `.mac` idiom, and that macOSBridge.bundle loads inside this process.
// The app delegate also applies the host preferences (HostServices.swift, ADR 0028) and starts the AppRuntime
// (RuntimeHost.swift, ADR 0026 §6), both before the first scene appears.

import DeviceKit
import FlowUI
import HomeKitAdapter
import Observation
import os
import SwiftUI
import UIKit

@main
struct SerenoApp: App {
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
final class AppDelegate: UIResponder, UIApplicationDelegate {
    private static let logger = Logger(subsystem: "sereno.app", category: "launch")

    /// Held for the process lifetime: the bridge owns the NSStatusItem and the power assertion.
    private var bridge: (any MacBridgeProtocol)?

    /// Login item, menu-bar mode, Dock icon, keep-awake; the bridge's delegate (ADR 0028 §2).
    private var hostServices: SerenoHostServices?

    /// The running system; `nil` in the `--homekit-probe` and `--perf-canvas` modes (ADR 0026 §6).
    private var runtimeHost: RuntimeHost?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // D-53: every system tooltip (`.help`) appears after 250 ms. AppKit's tooltip manager under Catalyst
        // reads this key (milliseconds); register it before any window exists.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 250])
        // D-111: temperatures are shown in the Mac's unit (stored and written in °C); set once, before the runtime.
        CapabilityValueFormatter.setDisplayTemperatureUnit(TemperatureUnit(locale: .autoupdatingCurrent))
        let diagnostics = LaunchDiagnostics.shared
        diagnostics.captureEnvironment()
        loadBridge(into: diagnostics)
        let summary = "idiom=\(diagnostics.idiom) interface=\(diagnostics.catalystInterface) "
            + "bridgeLoaded=\(diagnostics.bridgeLoaded)"
        Self.logger.notice("launch \(summary, privacy: .public)")
        let services = SerenoHostServices.launch(bridge: bridge)
        hostServices = services
        runtimeHost = RuntimeHost.launch(bridge: bridge)
        services.runtimeHost = runtimeHost
        runtimeHost?.console("host \(SerenoHostServices.describe(services.status))")
        return true
    }

    // MARK: Menu bar (MenuBar.swift)

    /// The app delegate is the end of the responder chain, so menu commands reach it when no responder takes them.
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        MenuBar.build(with: builder)
    }

    @objc func performShellCommand(_ sender: UICommand) {
        MenuBar.perform(sender)
    }

    /// Help › Sereno Help and ⌘? (D-172): the system Help item's standard action, relayed to open Docs.
    @objc func showHelp(_: Any?) {
        MenuActionRelay.shared.perform(.openDocs)
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        MenuBar.validate(command)
    }

    /// Stops the runtime (listener, scheduler, device source, running runs, hub; ADR 0026 §6). The process may
    /// exit before every step lands; runs it leaves `running` are marked `app_restart` at the next launch.
    func applicationWillTerminate(_: UIApplication) {
        guard let runtimeHost else { return }
        Task { await runtimeHost.stop() }
    }

    /// Loads Sereno.app/Contents/PlugIns/macOSBridge.bundle and calls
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
