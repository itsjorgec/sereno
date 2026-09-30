// swift-tools-version: 6.0
// FlowStore — SQLite access, migrations, Store-action user tables, event history.
// Depends on FlowEngine (model) and GRDB (ADR 0014). No UI, no HomeKit (PRD §5.1, §9).
import PackageDescription

let package = Package(
    name: "FlowStore",
    platforms: [.macOS("26.0"), .iOS("26.0"), .macCatalyst("26.0")],
    products: [
        .library(name: "FlowStore", targets: ["FlowStore"]),
    ],
    dependencies: [
        .package(path: "../FlowEngine"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "FlowStore",
            dependencies: [
                "FlowEngine",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "FlowStoreTests",
            dependencies: ["FlowStore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
