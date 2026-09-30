// ContentView.swift — temporary Phase 1 skeleton window.
//
// This view is scaffolding: a launch-diagnostics strip that proves the platform
// constraints hold (PRD §3 C1: `.mac` idiom; the AppKit bridge loads), above
// `FlowUI.RootView`, which at checkpoint (b) is the design-token gallery and
// later becomes the real app shell (PRD §11, DESIGN.md §12).

import DeviceKit
import FlowUI
import HomeKitAdapter
import SwiftUI
import UIKit

struct ContentView: View {
    private static let minimumWindowSize = CGSize(width: 900, height: 600)

    private let diagnostics = LaunchDiagnostics.shared
    @State private var probe = HomeKitProbe()

    var body: some View {
        if let launch = Self.scriptedPerfLaunch {
            CanvasHarnessRepresentable(.scripted(launch))
                .frame(minWidth: 1200, maxWidth: .infinity, minHeight: 800, maxHeight: .infinity)
        } else {
            diagnosticsBody
        }
    }

    /// `--perf-canvas <id>` (and not `--perf-interactive`): run the scripted canvas benchmark instead of the UI.
    private static let scriptedPerfLaunch: PerfCanvasLaunch? = {
        let launch = PerfCanvasLaunch.parse(CommandLine.arguments, environment: ProcessInfo.processInfo.environment)
        return launch.isScripted ? launch : nil
    }()

    private var diagnosticsBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                header
                facts
                footer
            }
            .padding(20)
            Divider()
            RootView()
        }
        .frame(
            minWidth: Self.minimumWindowSize.width,
            maxWidth: .infinity,
            minHeight: Self.minimumWindowSize.height,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .onAppear {
            applyMinimumWindowSize()
            if HomeKitProbe.isRequested {
                probe.start()
            }
        }
    }

    private var header: some View {
        Text("Launch diagnostics")
            .font(.headline)
            .foregroundStyle(.secondary)
    }

    private var facts: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 10) {
            fact("Interface idiom", diagnostics.idiom, healthy: diagnostics.idiom == "mac")
            fact("Catalyst interface", diagnostics.catalystInterface)
            fact("macOSBridge", diagnostics.bridgeLoaded ? "loaded" : "not loaded", healthy: diagnostics.bridgeLoaded)
            fact("Bridge version", diagnostics.bridgeVersion ?? "—")
            fact("FlowUI module", FlowUI.moduleName)
            fact("Device backend", "\(HomeKitAdapter.self) (\(DeviceKit.homeKitBackendID))")
            fact("Bundle identifier", Bundle.main.bundleIdentifier ?? "—")
            fact("Version", Self.versionString)
            if HomeKitProbe.isRequested {
                fact("HomeKit authorization", probe.authorization, healthy: probe.authorization.contains("authorized"))
                fact("HomeKit homes", probe.homeSummary)
                fact("HomeKit devices", probe.deviceSummary)
                fact("HomeKit health", probe.healthSummary)
            }
        }
    }

    private var footer: some View {
        Text(
            """
            HomeKit access is requested the first time a Flow touches a device. \
            Recover a denied prompt in System Settings › Privacy & Security › HomeKit.
            """
        )
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func fact(_ label: String, _ value: String, healthy: Bool? = nil) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
                .fontDesign(.monospaced)
                .textSelection(.enabled)
            Text(healthy.map { $0 ? "OK" : "FAIL" } ?? "")
                .font(.caption.weight(.bold))
                .foregroundStyle(healthy == true ? Color.green : Color.red)
        }
    }

    /// Catalyst windows take their minimum size from the scene, not from SwiftUI.
    private func applyMinimumWindowSize() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            windowScene.sizeRestrictions?.minimumSize = Self.minimumWindowSize
        }
    }

    private static var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }
}

#Preview {
    ContentView()
}
