// swift-tools-version: 6.0
// FlowEngine — Flow model, template language, scheduler, runner, run logs.
// Pure Swift: no UI, no HomeKit, no third-party dependencies (PRD §5.1, ADR 0016).
import PackageDescription

let package = Package(
    name: "FlowEngine",
    platforms: [.macOS("26.0"), .iOS("26.0"), .macCatalyst("26.0")],
    products: [
        .library(name: "FlowEngine", targets: ["FlowEngine"]),
    ],
    targets: [
        .target(
            name: "FlowEngine",
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "FlowEngineTests",
            dependencies: ["FlowEngine"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
