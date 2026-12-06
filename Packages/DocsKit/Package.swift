// swift-tools-version: 6.0
// DocsKit — the bundled Help pages (ADR 0043): page discovery under a docs root, front matter, a Markdown block model
// built on Foundation's own parser, links and anchors, and an in-memory search index.
// Pure Swift: the library imports Foundation only and depends on no other package (ADR 0016 rule (ii)). The TEST
// target depends on FlowFormat to validate the `json sereno-example` blocks of the real pages (ADR 0043 §4, §10);
// the library never does.
import PackageDescription

let package = Package(
    name: "DocsKit",
    platforms: [.macOS("26.0"), .iOS("26.0"), .macCatalyst("26.0")],
    products: [
        .library(name: "DocsKit", targets: ["DocsKit"]),
    ],
    dependencies: [
        .package(path: "../FlowFormat"),
    ],
    targets: [
        .target(
            name: "DocsKit",
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "DocsKitTests",
            dependencies: [
                "DocsKit",
                .product(name: "FlowFormat", package: "FlowFormat"),
            ],
            exclude: ["Fixtures"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
