// ContentView.swift — the window's root: FlowUI's `AppShellView` over the running `AppRuntime` (ADR 0027 §1).
//
// Launch flags keep the older surfaces reachable: `--perf-canvas` runs the scripted canvas benchmark,
// `--homekit-probe` the HomeKit probe, `--diagnostics` the launch-diagnostics strip that proves the platform
// constraints (PRD §3 C1: `.mac` idiom; the AppKit bridge loads) with the runtime's facts (ADR 0026 §6), and
// `--token-gallery` the DESIGN §2 token gallery.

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
        } else if let launch = Self.interactivePerfLaunch, let fixture = launch.fixture {
            // `scripts/perf-canvas.sh --interactive`: the real canvas over the fixture, no runtime.
            CanvasHarnessRepresentable(.interactive(rendererID: launch.renderer ?? "layers", fixture: fixture))
                .frame(minWidth: 1200, maxWidth: .infinity, minHeight: 800, maxHeight: .infinity)
        } else if HomeKitProbe.isRequested {
            HomeKitProbeView(probe: probe)
        } else if Self.arguments.contains("--diagnostics") {
            diagnosticsBody
        } else if Self.arguments.contains("--token-gallery") {
            TokenGalleryView()
                .onAppear { applyMinimumWindowSize() }
        } else if let host = RuntimeHost.shared {
            AppShellView(
                runtime: host.runtime, observer: host.observer, services: SerenoHostServices.shared,
                docs: Self.docsSource
            )
            .onAppear {
                applyMinimumWindowSize()
                // D-126: the window comes back at the size, position and full screen it had at the last quit.
                SerenoHostServices.shared?.restoreWindowFrame()
            }
        } else {
            diagnosticsBody
        }
    }

    private static let arguments = CommandLine.arguments

    /// The bundled Docs (ADR 0043 §2): `docs/guides` and the skill's examples, copied by the folder references in
    /// `App/project.yml` to `Contents/Resources/guides/` and `examples/`; the footer names this build's version.
    private static let docsSource: DocsSource = {
        let resources = Bundle.main.resourceURL
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let version = build.isEmpty || build == short ? short : "\(short) (\(build))"
        return DocsSource(
            root: resources?.appending(path: "guides", directoryHint: .isDirectory),
            examplesRoot: resources?.appending(path: "examples", directoryHint: .isDirectory),
            appVersion: version
        )
    }()

    /// `--perf-canvas <id> --perf-interactive`: the canvas harness in interactive mode.
    private static let interactivePerfLaunch: PerfCanvasLaunch? = {
        let launch = PerfCanvasLaunch.parse(CommandLine.arguments, environment: ProcessInfo.processInfo.environment)
        return launch.interactive && launch.renderer != nil ? launch : nil
    }()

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
            if let observer = RuntimeHost.shared?.observer {
                Divider()
                RuntimeFactsView(observer: observer)
                    .padding(20)
            }
            Spacer(minLength: 0)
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
            if let host = SerenoHostServices.shared?.status {
                fact("Host services", SerenoHostServices.describe(host))
                fact("Last sleep → wake", "\(Self.time(host.lastSleep)) → \(Self.time(host.lastWake))")
            }
            fact("FlowUI module", FlowUI.moduleName)
            fact("Device backend", "\(HomeKitAdapter.self) (\(DeviceKit.homeKitBackendID))")
            fact("Bundle identifier", Bundle.main.bundleIdentifier ?? "—")
            fact("Version", Self.versionString)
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

    private static func time(_ date: Date?) -> String {
        date?.formatted(date: .omitted, time: .shortened) ?? "—"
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
