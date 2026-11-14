// swift-tools-version: 6.0
// FlowFormat — .flow.json export/import schema, codecs, validation.
// Pure Swift; depends only on FlowEngine (PRD §5.1, §10, ADR 0016).
import PackageDescription

let package = Package(
    name: "FlowFormat",
    platforms: [.macOS("26.0"), .iOS("26.0"), .macCatalyst("26.0")],
    products: [
        .library(name: "FlowFormat", targets: ["FlowFormat"]),
        // ADR 0036: `swift run --package-path Packages/FlowFormat sereno-validate <file | ->`.
        .executable(name: "sereno-validate", targets: ["sereno-validate"]),
    ],
    dependencies: [
        .package(path: "../FlowEngine"),
    ],
    targets: [
        .target(
            name: "FlowFormat",
            dependencies: ["FlowEngine"],
            resources: [.copy("Schema")],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .executableTarget(
            name: "sereno-validate",
            dependencies: ["FlowFormat"],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "FlowFormatTests",
            dependencies: ["FlowFormat"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
