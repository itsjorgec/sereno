// swift-tools-version: 6.0
// DeviceKit — Device Abstraction Layer (PRD §12).
//   DeviceKit        pure protocols + models + DeviceHub actor (no HomeKit)
//   HomeKitAdapter   the ONLY target in the repo that imports HomeKit (PRD §5.1, ADR 0016);
//                    every file is wrapped in `#if canImport(HomeKit)` so `swift build` on macOS
//                    compiles it to an empty module
//   SimulatedBackend fixture-driven backend for contributors and CI (PRD §14)
import PackageDescription

let package = Package(
    name: "DeviceKit",
    platforms: [.macOS("26.0"), .iOS("26.0"), .macCatalyst("26.0")],
    products: [
        .library(name: "DeviceKit", targets: ["DeviceKit"]),
        .library(name: "HomeKitAdapter", targets: ["HomeKitAdapter"]),
        .library(name: "SimulatedBackend", targets: ["SimulatedBackend"]),
    ],
    dependencies: [
        .package(path: "../FlowEngine"),
    ],
    targets: [
        .target(
            name: "DeviceKit",
            dependencies: ["FlowEngine"],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .target(
            name: "HomeKitAdapter",
            dependencies: ["DeviceKit", "FlowEngine"],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .target(
            name: "SimulatedBackend",
            dependencies: ["DeviceKit", "FlowEngine"],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "DeviceKitTests",
            dependencies: ["DeviceKit", "SimulatedBackend", "FlowEngine"],
            resources: [.copy("Resources")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
