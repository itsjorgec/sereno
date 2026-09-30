// swift-tools-version: 6.0
// FlowServices — HTTP Request, Webhook listener, Notify, secrets and the app runtime (ADR 0026).

import PackageDescription

let package = Package(
    name: "FlowServices",
    platforms: [.macOS("26.0"), .iOS("26.0"), .macCatalyst("26.0")],
    products: [
        .library(name: "FlowServices", targets: ["FlowServices"]),
    ],
    dependencies: [
        .package(path: "../FlowEngine"),
        .package(path: "../FlowStore"),
        .package(path: "../DeviceKit"),
        .package(path: "../FlowFormat"),
    ],
    targets: [
        .target(
            name: "FlowServices",
            dependencies: [
                "FlowEngine",
                "FlowStore",
                .product(name: "DeviceKit", package: "DeviceKit"),
                "FlowFormat",
            ],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "FlowServicesTests",
            dependencies: [
                "FlowServices",
                .product(name: "SimulatedBackend", package: "DeviceKit"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
