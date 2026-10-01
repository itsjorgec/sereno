// CanvasEdgeSelectionTests — the pure click / delete / label rules behind edge selection (task 6.14e) and the
// preview host's edge selection.

import CoreGraphics
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas — edge selection rules")
@MainActor
struct CanvasEdgeSelectionTests {
    private let edge = Edge(from: "a", to: "b")
    private let other = Edge(from: "b", port: .true, to: "c")

    @Test("A click on an edge selects it alone, whatever was selected, ⇧ or not")
    func clickEdge() {
        #expect(CanvasSelectionRules.click(.edge(edge), additive: false, selection: [], selectedEdge: nil)
            == .selectEdge(edge))
        #expect(CanvasSelectionRules.click(.edge(edge), additive: false, selection: ["a", "c"], selectedEdge: nil)
            == .selectEdge(edge))
        #expect(CanvasSelectionRules.click(.edge(edge), additive: true, selection: ["a"], selectedEdge: nil)
            == .selectEdge(edge))
        #expect(CanvasSelectionRules.click(.edge(other), additive: false, selection: [], selectedEdge: edge)
            == .selectEdge(other))
        #expect(CanvasSelectionRules.click(.edge(edge), additive: false, selection: [], selectedEdge: edge) == .keep)
    }

    @Test("A click on empty canvas deselects an edge; ⇧click on empty canvas keeps it")
    func clickEmpty() {
        #expect(CanvasSelectionRules.click(.empty, additive: false, selection: [], selectedEdge: edge) == .clear)
        #expect(CanvasSelectionRules.click(.empty, additive: true, selection: [], selectedEdge: edge) == .keep)
        #expect(CanvasSelectionRules.click(.empty, additive: false, selection: [], selectedEdge: nil) == .keep)
        #expect(CanvasSelectionRules.click(.empty, additive: false, selection: ["a"], selectedEdge: nil) == .clear)
    }

    @Test("A click on a node replaces an edge selection; node click rules are unchanged otherwise")
    func clickNode() {
        #expect(CanvasSelectionRules.click(.node("a"), additive: false, selection: [], selectedEdge: edge)
            == .selectNodes(["a"]))
        #expect(CanvasSelectionRules.click(.node("a"), additive: false, selection: ["a"], selectedEdge: nil) == .keep)
        #expect(CanvasSelectionRules.click(.node("a"), additive: false, selection: ["a", "b"], selectedEdge: nil)
            == .selectNodes(["a"]))
        #expect(CanvasSelectionRules.click(.node("b"), additive: true, selection: ["a"], selectedEdge: nil)
            == .selectNodes(["a", "b"]))
        #expect(CanvasSelectionRules.click(.node("a"), additive: true, selection: ["a", "b"], selectedEdge: nil)
            == .selectNodes(["b"]))
    }

    @Test("A drag that starts on an edge is a marquee, not a node move (CanvasDragIntent)")
    func dragFromEdge() {
        #expect(CanvasDragIntent.decide(start: .empty, spaceDown: false, middleButton: false, shift: false)
            == .marquee)
    }

    @Test("⌫ / ⇧⌫ delete the selected edge before nodes; nothing selected deletes nothing")
    func deletion() {
        #expect(CanvasSelectionRules.deletion(selection: [], selectedEdge: edge, reconnecting: true) == .edge(edge))
        #expect(CanvasSelectionRules.deletion(selection: [], selectedEdge: edge, reconnecting: false) == .edge(edge))
        #expect(CanvasSelectionRules.deletion(selection: ["a"], selectedEdge: nil, reconnecting: false)
            == .actions(["a"], reconnecting: false))
        #expect(CanvasSelectionRules.deletion(selection: [], selectedEdge: nil, reconnecting: true) == .nothing)
        #expect(!CanvasSelectionRules.canDelete(selection: [], selectedEdge: nil))
        #expect(CanvasSelectionRules.canDelete(selection: [], selectedEdge: edge))
    }

    @Test("Labels name the endpoints, the port when it is not the default, and the selected state")
    func labels() {
        let flow = Flow(
            slug: "f",
            name: "F",
            actions: [
                Action(slug: "check", type: .condition, name: "Check", position: Point(x: 0, y: 0)),
                Action(slug: "lamp", type: .transform, name: "Lamp", position: Point(x: 0, y: 140)),
            ],
            edges: [Edge(from: "check", port: .true, to: "lamp")]
        )
        let edge = Edge(from: "check", port: .true, to: "lamp")
        #expect(CanvasSelectionRules.title(of: edge, in: flow) == "Edge Check (true) → Lamp")
        #expect(CanvasSelectionRules.accessibilityLabel(of: edge, in: flow, selected: true)
            == "edge from Check (true) to Lamp, selected")
        #expect(CanvasSelectionRules.accessibilityLabel(of: Edge(from: "lamp", to: "ghost"), in: flow, selected: false)
            == "edge from Lamp to ghost")
    }

    @Test("Preview host: one selection at a time, deleting the selected edge clears it")
    func previewHost() {
        let host = CanvasPreviewHost(flow: CanvasSceneDiffTests.base)
        let edge = host.flow.edges[0]
        host.setSelection(["a"])
        host.setSelectedEdge(edge)
        #expect(host.selection.isEmpty)
        #expect(host.selectedEdge == edge)
        host.deleteEdge(edge)
        #expect(host.selectedEdge == nil)
        #expect(!host.flow.edges.contains(edge))
        host.setSelectedEdge(host.flow.edges.first)
        host.setSelection(["a"])
        #expect(host.selectedEdge == nil)
    }
}
