// CanvasSceneDiffTests — the diff plan `LayerTreeRenderer.apply(scene:)` executes (ADR 0027 §4: only changed
// layers are touched).

import CoreGraphics
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas scene diff")
struct CanvasSceneDiffTests {
    static let base = Flow(
        slug: "f", name: "F",
        actions: [
            Action(slug: "a", type: .deviceEvent, name: "A", position: Point(x: 0, y: 0)),
            Action(slug: "b", type: .condition, name: "B", position: Point(x: 0, y: 200)),
            Action(slug: "c", type: .notify, name: "C", position: Point(x: -200, y: 400)),
            Action(slug: "d", type: .notify, name: "D", position: Point(x: 200, y: 400)),
        ],
        edges: [
            Edge(from: "a", to: "b"),
            Edge(from: "b", port: .true, to: "c"),
            Edge(from: "b", port: .false, to: "d"),
        ]
    )

    private func diff(_ change: (inout Flow) -> Void) -> CanvasSceneDiff {
        var flow = Self.base
        change(&flow)
        return CanvasSceneDiff(from: CanvasScene(flow: Self.base), to: CanvasScene(flow: flow))
    }

    @Test("An identical scene is an empty plan")
    func identical() {
        #expect(diff { _ in }.isEmpty)
    }

    @Test("Moving a node moves it and re-routes only its incident edges")
    func move() {
        let plan = diff { $0.actions[1].position = Point(x: 40, y: 220) }
        #expect(plan.movedNodes == ["b"])
        #expect(plan.updatedNodes.isEmpty && plan.rebuiltNodes.isEmpty)
        #expect(plan.reroutedEdges == Set(Self.base.edges))
        let leaf = diff { $0.actions[2].position = Point(x: -240, y: 400) }
        #expect(leaf.reroutedEdges == [Edge(from: "b", port: .true, to: "c")])
    }

    @Test("Renaming, disabling and re-badging update in place")
    func update() {
        let plan = diff {
            $0.actions[2].name = "Renamed"
            $0.actions[3].enabled = false
        }
        #expect(plan.updatedNodes == ["c", "d"])
        #expect(plan.movedNodes.isEmpty && plan.rebuiltNodes.isEmpty && plan.reroutedEdges.isEmpty)
    }

    @Test("Adding a note grows the node: rebuilt, and its output edges re-routed with the bottom edge")
    func footerRebuild() {
        let plan = diff { $0.actions[1].notes = "check" }
        #expect(plan.rebuiltNodes == ["b"])
        #expect(plan.updatedNodes.isEmpty)
        // Output ports sit on the bottom edge, which moved down 20 pt.
        #expect(plan.reroutedEdges == [Edge(from: "b", port: .true, to: "c"), Edge(from: "b", port: .false, to: "d")])
    }

    @Test("Connecting the error port adds a port: rebuilt; plain connects only restyle port fills")
    func connections() {
        let error = diff { $0.edges.append(Edge(from: "c", port: .error, to: "d")) }
        #expect(error.rebuiltNodes == ["c"])
        #expect(error.addedEdges == [Edge(from: "c", port: .error, to: "d")])
        #expect(error.connectedChanged.isEmpty) // d already had an input

        let removed = diff { $0.edges.removeAll { $0.to == "d" } }
        #expect(removed.removedEdges == [Edge(from: "b", port: .false, to: "d")])
        #expect(removed.connectedChanged == ["b", "d"])
        #expect(removed.rebuiltNodes.isEmpty)
    }

    @Test("Added and removed nodes, in scene order")
    func addRemove() {
        let plan = diff {
            $0.actions.removeAll { $0.slug == "d" }
            $0.edges.removeAll { $0.to == "d" }
            $0.actions.append(Action(slug: "e", type: .delay, name: "E", position: Point(x: 0, y: 600)))
            $0.edges.append(Edge(from: "c", to: "e"))
        }
        #expect(plan.removedNodes == ["d"])
        #expect(plan.addedNodes == ["e"])
        #expect(plan.addedEdges == [Edge(from: "c", to: "e")])
        #expect(plan.connectedChanged == ["b", "c"])
    }

    @Test("A scene sharing no node with the old one is unrelated (full rebuild)")
    func unrelated() {
        let other = Flow(slug: "g", name: "G", actions: [Action(slug: "z", type: .delay, name: "Z")])
        let plan = CanvasSceneDiff(from: CanvasScene(flow: Self.base), to: CanvasScene(flow: other))
        #expect(plan.isUnrelated)
        #expect(!plan.isEmpty)
        let fromEmpty = CanvasSceneDiff(from: CanvasScene(nodes: [], edges: []), to: CanvasScene(flow: other))
        #expect(!fromEmpty.isUnrelated)
        #expect(fromEmpty.addedNodes == ["z"])
    }

    @Test("A run overlay's error re-badges and grows the failed node")
    func overlay() {
        let overlay = CanvasRunOverlay(
            runID: RunID(),
            nodes: [
                "a": .init(status: .succeeded, durationMilliseconds: 2),
                "b": .init(status: .succeeded, durationMilliseconds: 3),
                "c": .init(status: .failed, error: RunError(code: "timeout", message: "timed out")),
            ],
            edges: [:],
            isLive: false
        )
        let plan = CanvasSceneDiff(
            from: CanvasScene(flow: Self.base), to: CanvasScene(flow: Self.base, overlay: overlay)
        )
        #expect(plan.updatedNodes == ["a", "b"])
        #expect(plan.rebuiltNodes == ["c"])
        #expect(CanvasScene(flow: Self.base, overlay: overlay).node("c")?.footer == "timed out")
        #expect(CanvasScene(flow: Self.base, overlay: overlay).node("c")?.badge == .error)
    }
}
