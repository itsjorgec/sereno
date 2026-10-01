// CanvasInteractionMathTests — snap, alignment guides, splice hit, marquee, keyboard navigation, zoom
// steps, level-of-detail crossings and the minimap projection (DESIGN §5, §7; ADR 0015).

import CoreGraphics
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas interaction math")
struct CanvasInteractionMathTests {
    // MARK: Snap

    @Test("Snap lands the anchor's origin on the 8 pt grid")
    func snap() {
        let delta = CanvasSnap.snappedDelta(CGVector(dx: 13, dy: -5), anchor: CGPoint(x: 3, y: 10))
        #expect(delta == CGVector(dx: 13, dy: -2)) // 3+13=16 ✓, 10-5=5 → 8
        let exact = CanvasSnap.snappedDelta(CGVector(dx: 8, dy: 8), anchor: .zero)
        #expect(exact == CGVector(dx: 8, dy: 8))
        #expect(CanvasSnap.snappedDelta(CGVector(dx: 3, dy: 4), anchor: .zero, step: 0) == CGVector(dx: 3, dy: 4))
    }

    // MARK: Guides

    @Test("Guides snap the nearest edge or centre within the threshold on each axis")
    func guides() {
        let neighbour = CGRect(x: 0, y: 0, width: 280, height: 56)
        // Moving box whose left edge is 4 pt right of the neighbour's left edge, far below it.
        let moving = CGRect(x: 4, y: 300, width: 280, height: 56)
        let result = CanvasAlignment.align(moving: moving, statics: [neighbour], threshold: 6)
        #expect(result.adjustment == CGVector(dx: -4, dy: 0))
        #expect(result.guides.count == 1)
        let guide = result.guides.first
        #expect(guide?.axis == .vertical)
        #expect(guide?.position == 0)
        #expect(guide?.start == 0 - CanvasInteractionMetrics.guideOverhang)
        #expect(guide?.end == 356 + CanvasInteractionMetrics.guideOverhang)
    }

    @Test("Centres align too, and nothing snaps beyond the threshold")
    func guideCentres() {
        let neighbour = CGRect(x: 500, y: 100, width: 280, height: 76) // midY = 138
        let moving = CGRect(x: 0, y: 112, width: 280, height: 56) // midY = 140
        let result = CanvasAlignment.align(moving: moving, statics: [neighbour], threshold: 6)
        #expect(result.adjustment == CGVector(dx: 0, dy: -2))
        #expect(result.guides.map(\.axis) == [.horizontal])
        let far = CanvasAlignment.align(moving: moving.offsetBy(dx: 0, dy: 100), statics: [neighbour], threshold: 6)
        #expect(far.guides.isEmpty && far.adjustment == .zero)
    }

    @Test("The guide threshold is 6 screen points: 6 pt at 100%, 12 pt at 50%, 3 pt at 200%")
    func guideThreshold() {
        #expect(CanvasAlignment.threshold(forScale: 1) == 6)
        #expect(CanvasAlignment.threshold(forScale: 0.5) == 12)
        #expect(CanvasAlignment.threshold(forScale: 2) == 3)
    }

    // MARK: Splice

    @Test("A node centre within 24 pt of an edge makes it the splice target, edges touching the node excluded")
    func splice() {
        let straight = CanvasEdge(
            edge: Edge(from: "a", to: "c"),
            start: CGPoint(x: 100, y: 0),
            end: CGPoint(x: 100, y: 400)
        )
        let other = CanvasEdge(
            edge: Edge(from: "x", to: "y"),
            start: CGPoint(x: 600, y: 0),
            end: CGPoint(x: 600, y: 400)
        )
        let edges = [straight, other]
        #expect(CanvasSplice.target(center: CGPoint(x: 120, y: 200), slug: "b", edges: edges) == straight.edge)
        #expect(CanvasSplice.target(center: CGPoint(x: 130, y: 200), slug: "b", edges: edges) == nil)
        #expect(CanvasSplice.target(center: CGPoint(x: 110, y: 200), slug: "a", edges: edges) == nil)
    }

    @Test("Curve distance follows the bezier, not its bounding box")
    func curveDistance() {
        let curve = CanvasEdge(edge: Edge(from: "a", to: "b"), start: .zero, end: CGPoint(x: 300, y: 300))
        let midpoint = CanvasSplice.bezierPoint(curve, at: 0.5)
        #expect(abs(midpoint.x - 150) < 0.001 && abs(midpoint.y - 150) < 0.001)
        #expect(CanvasSplice.distanceToCurve(midpoint, curve) < 0.5)
        // The bounding box corner is inside the box but far from the curve.
        #expect(CanvasSplice.distanceToCurve(CGPoint(x: 290, y: 10), curve) > 100)
    }

    // MARK: Marquee

    @Test("Marquee selects intersecting nodes, adding to the base with ⇧")
    func marquee() {
        let viewport = CanvasViewport(scale: 0.5, offset: CGPoint(x: 10, y: 10))
        let rect = CanvasMarquee.canvasRect(from: CGPoint(x: 110, y: 60), to: CGPoint(x: 10, y: 10), viewport: viewport)
        #expect(rect == CGRect(x: 0, y: 0, width: 200, height: 100))
        let nodes = [
            CanvasNode(
                slug: "in",
                name: "",
                subtitle: "",
                type: .delay,
                frame: CGRect(x: 150, y: 50, width: 280, height: 56),
                inputPort: nil,
                outputPorts: [:]
            ),
            CanvasNode(
                slug: "out",
                name: "",
                subtitle: "",
                type: .delay,
                frame: CGRect(x: 300, y: 300, width: 280, height: 56),
                inputPort: nil,
                outputPorts: [:]
            ),
        ]
        #expect(CanvasMarquee.selection(in: rect, nodes: nodes, base: []) == ["in"])
        #expect(CanvasMarquee.selection(in: rect, nodes: nodes, base: ["out"]) == ["in", "out"])
    }

    // MARK: Navigation

    @Test("⇥ / ⇧⇥ walk FlowGraph.topologicalOrder() and wrap")
    func tabOrder() {
        let order: [Slug] = ["a", "b", "c"]
        #expect(CanvasNavigation.step(from: [], in: order, forward: true) == "a")
        #expect(CanvasNavigation.step(from: [], in: order, forward: false) == "c")
        #expect(CanvasNavigation.step(from: ["a"], in: order, forward: true) == "b")
        #expect(CanvasNavigation.step(from: ["c"], in: order, forward: true) == "a")
        #expect(CanvasNavigation.step(from: ["a"], in: order, forward: false) == "c")
        #expect(CanvasNavigation.step(from: ["a"], in: [], forward: true) == nil)
    }

    @Test("⇥ order on a real Flow and ⌘↑ / ⌘↓ jumps")
    func graphOrder() {
        let flow = CanvasSceneDiffTests.base
        let order = flow.graph.topologicalOrder()
        #expect(order == ["a", "b", "c", "d"])
        #expect(CanvasNavigation.jump(from: ["b"], in: flow, upstream: true) == "a")
        #expect(CanvasNavigation.jump(from: ["b"], in: flow, upstream: false) == "c")
        #expect(CanvasNavigation.jump(from: ["a"], in: flow, upstream: true) == nil)
        #expect(CanvasNavigation.jump(from: [], in: flow, upstream: false) == nil)
    }

    @Test("Arrow nudge is 1 pt, ⇧ 10 pt")
    func nudge() {
        #expect(CanvasNavigation.nudge(dx: -1, dy: 0, large: false) == CGVector(dx: -1, dy: 0))
        #expect(CanvasNavigation.nudge(dx: 0, dy: 1, large: true) == CGVector(dx: 0, dy: 10))
    }

    // MARK: Zoom

    @Test("⌘+ / ⌘− step 1.2× and clamp to 10–300%")
    func zoomSteps() {
        #expect(abs(CanvasZoom.stepped(1, zoomIn: true) - 1.2) < 1e-9)
        #expect(abs(CanvasZoom.stepped(1.2, zoomIn: false) - 1) < 1e-9)
        #expect(CanvasZoom.stepped(2.9, zoomIn: true) == 3)
        #expect(CanvasZoom.stepped(0.11, zoomIn: false) == 0.1)
    }

    @Test("Zoom keeps the anchor fixed; centring puts a canvas point mid-view")
    func zoomAnchor() {
        let start = CanvasViewport(scale: 1, offset: CGPoint(x: 40, y: 20))
        let anchor = CGPoint(x: 300, y: 200)
        let before = start.canvasPoint(from: anchor)
        let zoomed = CanvasZoom.viewport(start, scale: 2, around: anchor)
        #expect(zoomed.scale == 2)
        let after = zoomed.canvasPoint(from: anchor)
        #expect(abs(after.x - before.x) < 1e-9 && abs(after.y - before.y) < 1e-9)
        let centred = CanvasZoom.centered(on: CGPoint(x: 100, y: 50), scale: 0.5, in: CGSize(width: 800, height: 600))
        #expect(centred.viewPoint(from: CGPoint(x: 100, y: 50)) == CGPoint(x: 400, y: 300))
    }

    @Test("Fit bounds: the selection when more than one node is selected, else everything")
    func fitBounds() {
        let scene = CanvasScene(flow: CanvasSceneDiffTests.base)
        let all = CanvasZoom.fitBounds(nodes: scene.nodes, selection: ["c"])
        #expect(all == scene.nodes.map(\.frame).reduce(CGRect.null) { $0.union($1) })
        let picked = CanvasZoom.fitBounds(nodes: scene.nodes, selection: ["c", "d"])
        #expect(picked == scene.node("c")?.frame.union(scene.node("d")?.frame ?? .null))
        #expect(CanvasZoom.fitBounds(nodes: [], selection: []) == nil)
    }

    @Test("The ease curve starts at 0, ends at 1 and front-loads (cubic-bezier(0.2, 0.8, 0.2, 1))")
    func ease() {
        #expect(CanvasZoom.ease(0) < 0.001)
        #expect(CanvasZoom.ease(1) > 0.999)
        #expect(CanvasZoom.ease(0.5) > 0.8)
        let mid = CanvasZoom.interpolate(
            .identity,
            CanvasViewport(scale: 3, offset: CGPoint(x: 10, y: 20)),
            progress: 0.5
        )
        #expect(mid == CanvasViewport(scale: 2, offset: CGPoint(x: 5, y: 10)))
    }

    // MARK: Level of detail

    @Test("Level-of-detail switches once per threshold crossing (ADR 0015: below 35%)")
    func levelOfDetail() {
        let threshold = CanvasOptions().levelOfDetailZoom
        #expect(threshold == 0.35)
        #expect(CanvasLevelOfDetail.isDetailed(scale: 0.35, threshold: threshold))
        #expect(!CanvasLevelOfDetail.isDetailed(scale: 0.34, threshold: threshold))
        #expect(CanvasLevelOfDetail.crossing(from: 1, to: 0.3, threshold: threshold) == false)
        #expect(CanvasLevelOfDetail.crossing(from: 0.3, to: 0.2, threshold: threshold) == nil)
        #expect(CanvasLevelOfDetail.crossing(from: 0.2, to: 0.5, threshold: threshold) == true)
        #expect(CanvasLevelOfDetail.crossing(from: 0.5, to: 2, threshold: threshold) == nil)
    }

    @Test("Chunked passes visit visible nodes first, each node once")
    func passOrder() {
        let order = CanvasLevelOfDetail.passOrder(count: 6, visible: [4, 2, 4, 9])
        #expect(order == [4, 2, 0, 1, 3, 5])
        #expect(CanvasLevelOfDetail.chunks(order, size: 4) == [[4, 2, 0, 1], [3, 5]])
        #expect(CanvasLevelOfDetail.chunks([], size: 24).isEmpty)
    }

    // MARK: Minimap

    @Test("Minimap projection fits content ∪ viewport into 180×120 with padding and round-trips points")
    func minimap() {
        let content = CGRect(x: 0, y: 0, width: 1000, height: 500)
        let visible = CGRect(x: 200, y: 100, width: 400, height: 200)
        let projection = MinimapProjection(content: content, visible: visible)
        #expect(abs(projection.scale - 0.16) < 1e-9) // min(160/1000, 100/500)
        let mapped = projection.mapRect(content)
        #expect(abs(mapped.midX - 90) < 1e-9 && abs(mapped.midY - 60) < 1e-9)
        let point = CGPoint(x: 321, y: 123)
        let back = projection.canvasPoint(projection.mapPoint(point))
        #expect(abs(back.x - point.x) < 1e-9 && abs(back.y - point.y) < 1e-9)
        #expect(abs(projection.viewportRect.width - 64) < 1e-9)
    }

    @Test("A viewport outside the content widens the projection; visibility needs 600 pt and the option")
    func minimapUnion() {
        let content = CGRect(x: 0, y: 0, width: 100, height: 100)
        let visible = CGRect(x: 900, y: 0, width: 100, height: 100)
        let projection = MinimapProjection(content: content, visible: visible)
        #expect(projection.mapRect(content).minX >= 0 && projection.viewportRect.maxX <= 180)
        #expect(MinimapProjection.isVisible(canvasWidth: 600, option: true))
        #expect(!MinimapProjection.isVisible(canvasWidth: 599, option: true))
        #expect(!MinimapProjection.isVisible(canvasWidth: 1200, option: false))
    }
}
