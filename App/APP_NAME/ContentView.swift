// ContentView.swift — temporary Phase 1 skeleton window.
//
// This view is scaffolding. It exists so `scripts/build-app.sh --open` produces
// something that visibly proves the platform constraints hold, and it is
// replaced by `FlowUI.RootView` (PRD §11, DESIGN.md) as soon as that lands.

import FlowUI
import HomeKitAdapter
import SwiftUI
import UIKit

struct ContentView: View {
    private static let minimumWindowSize = CGSize(width: 900, height: 600)

    private let diagnostics = LaunchDiagnostics.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            header
            Divider()
            facts
            Spacer(minLength: 0)
            footer
        }
        .padding(32)
        .frame(
            minWidth: Self.minimumWindowSize.width,
            maxWidth: .infinity,
            minHeight: Self.minimumWindowSize.height,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .onAppear(perform: applyMinimumWindowSize)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("APP_NAME — Phase 1 skeleton")
                .font(.largeTitle.weight(.semibold))
            Text("Placeholder shell. The canvas UI arrives with FlowUI.RootView.")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private var facts: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 10) {
            fact("Interface idiom", diagnostics.idiom, healthy: diagnostics.idiom == "mac")
            fact("Catalyst interface", diagnostics.catalystInterface)
            fact("macOSBridge", diagnostics.bridgeLoaded ? "loaded" : "not loaded", healthy: diagnostics.bridgeLoaded)
            fact("Bridge version", diagnostics.bridgeVersion ?? "—")
            fact("FlowUI module", FlowUI.moduleName)
            fact("Device backend", HomeKitAdapterModule.backendID)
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

    private static var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }
}

#Preview {
    ContentView()
}
