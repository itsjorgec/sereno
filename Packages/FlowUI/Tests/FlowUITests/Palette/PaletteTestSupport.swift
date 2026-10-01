// PaletteTestSupport — flows shared by the palette, auto-layout and menu tests.

import CoreGraphics
import FlowEngine
@testable import FlowUI
import Foundation

enum PaletteFixture {
    static func action(
        _ slug: String,
        _ type: ActionType,
        x: Double,
        y: Double,
        config: [String: JSONValue] = [:]
    ) -> Action {
        Action(
            slug: Slug(rawValue: slug) ?? "x",
            type: type,
            name: slug.capitalized,
            config: config,
            position: Point(x: x, y: y)
        )
    }

    /// `a → b → d`, `a → c → d`, `a → d`: a diamond with a long edge, scrambled on the canvas.
    static func diamond() -> Flow {
        Flow(
            slug: "diamond", name: "Diamond",
            actions: [
                action("a", .schedule, x: 400, y: 10),
                action("b", .transform, x: 900, y: 20),
                action("c", .transform, x: 100, y: 30),
                action("d", .notify, x: 500, y: 40),
            ],
            edges: [
                Edge(from: "a", to: "b"), Edge(from: "a", to: "c"), Edge(from: "b", to: "d"),
                Edge(from: "c", to: "d"), Edge(from: "a", to: "d"),
            ]
        )
    }

    /// Two independent chains whose second layer is crossed on the canvas.
    static func crossed() -> Flow {
        Flow(
            slug: "crossed", name: "Crossed",
            actions: [
                action("a1", .schedule, x: 0, y: 0),
                action("a2", .webhook, x: 400, y: 0),
                action("b1", .notify, x: 400, y: 200),
                action("b2", .notify, x: 0, y: 200),
            ],
            edges: [Edge(from: "a1", to: "b1"), Edge(from: "a2", to: "b2")]
        )
    }

    /// A Flow with searchable config text.
    static func porch() -> Flow {
        Flow(
            slug: "porch", name: "Porch lights",
            tags: ["evening"],
            actions: [
                action(
                    "motion",
                    .deviceEvent,
                    x: 0,
                    y: 0,
                    config: ["capability": "motion", "device_id": "$device.porch"]
                ),
                action(
                    "alert", .notify, x: 0, y: 140,
                    config: ["title": "Someone is at the door", "body": "{{ motion.value }}"]
                ),
                action("lamp", .deviceAction, x: 0, y: 280, config: ["value": true, "level": 80]),
            ],
            edges: [Edge(from: "motion", to: "alert"), Edge(from: "alert", to: "lamp")]
        )
    }

    static func garage() -> Flow {
        Flow(
            slug: "garage", name: "Garage door alert",
            actions: [
                action("door", .deviceEvent, x: 0, y: 0, config: ["capability": "contact"]),
                action("tell", .notify, x: 0, y: 140, config: ["title": "Garage is open"]),
            ],
            edges: [Edge(from: "door", to: "tell")]
        )
    }

    static func frames(_ positions: [Slug: Point]) -> [CGRect] {
        positions.values.map {
            CGRect(
                x: $0.x,
                y: $0.y,
                width: Double(DesignTokens.Metrics.nodeWidth),
                height: Double(DesignTokens.Metrics.nodeMinHeight)
            )
        }
    }

    static func overlaps(_ frames: [CGRect]) -> Bool {
        for (index, frame) in frames.enumerated() {
            for other in frames[(index + 1)...] where frame.intersects(other) {
                return true
            }
        }
        return false
    }

    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Palette/
        .deletingLastPathComponent() // FlowUITests/
        .deletingLastPathComponent() // Tests/
        .deletingLastPathComponent() // FlowUI/
        .deletingLastPathComponent() // Packages/
        .deletingLastPathComponent() // repo root

    static var runnerFixtureURLs: [URL] {
        let directory = repoRoot.appendingPathComponent("Fixtures/runner")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".flow.json") }.sorted().map { directory.appendingPathComponent($0) }
    }
}
