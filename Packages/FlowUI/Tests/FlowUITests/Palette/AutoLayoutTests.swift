// AutoLayoutTests — DESIGN §5 "Auto-layout": layers, pitches, stability, no overlaps on the runner fixtures.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Auto-layout")
@MainActor
struct AutoLayoutTests {
    @Test("layers are longest-path depths: the long edge a → d does not pull d up")
    func longestPathLayers() {
        let layers = AutoLayout.layers(in: PaletteFixture.diamond())
        #expect(layers == ["a": 0, "b": 1, "c": 1, "d": 2])
    }

    @Test("a chain is one node per layer, 140 pt apart, keeping the top edge")
    func rowPitch() {
        let flow = Flow(slug: "c", name: "C", actions: [
            PaletteFixture.action("x", .schedule, x: 50, y: 70),
            PaletteFixture.action("y", .notify, x: 900, y: 10),
            PaletteFixture.action("z", .notify, x: 20, y: 500),
        ], edges: [Edge(from: "x", to: "y"), Edge(from: "y", to: "z")])
        let positions = AutoLayout.positions(in: flow)
        #expect(positions["x"]?.y == 10)
        #expect(positions["y"]?.y == 150)
        #expect(positions["z"]?.y == 290)
        // One node per layer sits on the bounding box's centre line.
        #expect(Set(positions.values.map(\.x)).count == 1)
    }

    @Test("siblings in a layer are 340 pt apart and centred on the original bounding box")
    func columnPitch() throws {
        let positions = AutoLayout.positions(in: PaletteFixture.diamond())
        let left = try #require(positions["b"])
        let right = try #require(positions["c"])
        #expect(abs(left.x - right.x) == 340)
        let centre = (left.x + right.x) / 2 + 140
        #expect(centre == (100 + 900 + 280) / 2) // x range of the original nodes plus the node width
    }

    @Test("diamond layers by y: 0, 1, 2")
    func diamondRows() throws {
        let positions = AutoLayout.positions(in: PaletteFixture.diamond())
        let top = try #require(positions["a"]?.y)
        #expect(positions["b"]?.y == top + 140)
        #expect(positions["c"]?.y == top + 140)
        #expect(positions["d"]?.y == top + 280)
    }

    @Test("a barycentre pass uncrosses two chains")
    func uncrosses() throws {
        let positions = AutoLayout.positions(in: PaletteFixture.crossed())
        let a1 = try #require(positions["a1"]), b1 = try #require(positions["b1"])
        let a2 = try #require(positions["a2"]), b2 = try #require(positions["b2"])
        #expect(a1.x == b1.x)
        #expect(a2.x == b2.x)
        #expect(a1.x < a2.x)
    }

    @Test("layout is stable: laying out a laid-out Flow changes nothing")
    func idempotent() {
        var flow = PaletteFixture.diamond()
        let first = AutoLayout.positions(in: flow)
        for index in flow.actions.indices {
            flow.actions[index].position = first[flow.actions[index].slug] ?? .zero
        }
        #expect(AutoLayout.positions(in: flow) == first)
    }

    @Test("the same Flow gives the same layout every time")
    func deterministic() {
        let flow = PaletteFixture.diamond()
        #expect(AutoLayout.positions(in: flow) == AutoLayout.positions(in: flow))
    }

    @Test("a subset only moves its own nodes and layers among themselves")
    func subset() {
        let flow = PaletteFixture.diamond()
        let positions = AutoLayout.positions(in: flow, targets: ["b", "c"])
        #expect(Set(positions.keys) == ["b", "c"])
        #expect(positions["b"]?.y == positions["c"]?.y)
    }

    @Test("fewer than two nodes is nothing to lay out")
    func tooFew() {
        #expect(AutoLayout.positions(in: PaletteFixture.diamond(), targets: ["a"]).isEmpty)
        #expect(AutoLayout.positions(in: Flow(slug: "e", name: "E")).isEmpty)
    }

    @Test("unconnected nodes share layer 0 side by side")
    func unconnected() throws {
        let flow = Flow(slug: "u", name: "U", actions: [
            PaletteFixture.action("p", .schedule, x: 300, y: 0),
            PaletteFixture.action("q", .webhook, x: 0, y: 0),
        ])
        let positions = AutoLayout.positions(in: flow)
        let right = try #require(positions["p"]), left = try #require(positions["q"])
        #expect(right.y == left.y)
        #expect(left.x < right.x) // current left-to-right order is kept
        #expect(right.x - left.x == 340)
    }

    @Test("a cycle does not hang and still gives every node a position")
    func cycle() {
        let flow = Flow(slug: "cy", name: "Cy", actions: [
            PaletteFixture.action("m", .transform, x: 0, y: 0),
            PaletteFixture.action("n", .transform, x: 0, y: 100),
        ], edges: [Edge(from: "m", to: "n"), Edge(from: "n", to: "m")])
        #expect(AutoLayout.positions(in: flow).count == 2)
    }

    @Test("no overlaps and 140 pt rows on every runner fixture", arguments: PaletteFixture.runnerFixtureURLs)
    func runnerFixtures(url: URL) throws {
        let flow = try CanvasPreviewHost(contentsOf: url).flow
        let positions = AutoLayout.positions(in: flow)
        #expect(positions.count == flow.actions.count || flow.actions.count < 2)
        #expect(!PaletteFixture.overlaps(PaletteFixture.frames(positions)))
        let layers = AutoLayout.layers(in: flow)
        let top = positions.values.map(\.y).min() ?? 0
        for (slug, point) in positions {
            #expect(point.y == top + Double(layers[slug] ?? 0) * 140)
        }
        // Stable on re-run.
        var laidOut = flow
        for index in laidOut.actions.indices {
            laidOut.actions[index].position = positions[laidOut.actions[index].slug] ?? .zero
        }
        #expect(AutoLayout.positions(in: laidOut) == positions)
    }

    @Test("a fixture's edges point downward after layout")
    func edgesPointDown() throws {
        let url = try #require(PaletteFixture.runnerFixtureURLs.first { $0.lastPathComponent == "fan-in.flow.json" })
        let flow = try CanvasPreviewHost(contentsOf: url).flow
        let positions = AutoLayout.positions(in: flow)
        for edge in flow.edges {
            let from = try #require(positions[edge.from]), to = try #require(positions[edge.to])
            #expect(from.y < to.y)
        }
    }

    @Test("the 500-node perf fixture lays out without overlaps")
    func perfFixture() throws {
        let url = PaletteFixture.repoRoot.appendingPathComponent("Fixtures/perf-500x800.flow.json")
        let flow = try CanvasPreviewHost(contentsOf: url).flow
        let positions = AutoLayout.positions(in: flow)
        #expect(positions.count == 500)
        #expect(!PaletteFixture.overlaps(PaletteFixture.frames(positions)))
    }
}
