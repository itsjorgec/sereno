// swift-tools-version: 6.0
// FlowUI — canvas, inspector, run viewer, settings (SwiftUI + UIKit/Core Animation for the canvas).
// Depends on every other package (DocsKit for the Docs section, ADR 0043); never imports HomeKit directly
// (PRD §5.1, ADR 0016).
// `swift build` on macOS must keep working for the SwiftUI-only parts; UIKit code is guarded with
// `#if canImport(UIKit)` and is exercised by the Catalyst app build.
import PackageDescription

let package = Package(
    name: "FlowUI",
    platforms: [.macOS("26.0"), .iOS("26.0"), .macCatalyst("26.0")],
    products: [
        .library(name: "FlowUI", targets: ["FlowUI"]),
    ],
    dependencies: [
        .package(path: "../FlowEngine"),
        .package(path: "../FlowFormat"),
        .package(path: "../FlowStore"),
        .package(path: "../DeviceKit"),
        .package(path: "../FlowServices"),
        .package(path: "../DocsKit"),
    ],
    targets: [
        .target(
            name: "FlowUI",
            dependencies: [
                "FlowEngine",
                "FlowFormat",
                "FlowStore",
                .product(name: "DeviceKit", package: "DeviceKit"),
                .product(name: "SimulatedBackend", package: "DeviceKit"),
                "FlowServices",
                "DocsKit",
            ],
            resources: [.process("Resources")],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "FlowUITests",
            dependencies: ["FlowUI"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
