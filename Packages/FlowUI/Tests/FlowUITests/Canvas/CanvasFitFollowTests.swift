// CanvasFitFollowTests — the opening fit follows the window until the user moves the view; after that a resize
// keeps the zoom and the centre (D-126, DESIGN §5).

import CoreGraphics
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas fit follows the window")
struct CanvasFitFollowTests {
    private static func node(_ slug: Slug, _ frame: CGRect) -> CanvasNode {
        CanvasNode(slug: slug, name: "", subtitle: "", type: .delay, frame: frame, inputPort: nil, outputPorts: [:])
    }

    /// A Flow 1,200 × 400 pt wide: too wide for a small window at 100%, so the fit zooms out.
    private static let nodes = [
        node("a", CGRect(x: 0, y: 0, width: 280, height: 56)),
        node("b", CGRect(x: 920, y: 344, width: 280, height: 56)),
        node("c", CGRect(x: 460, y: 160, width: 280, height: 56)),
    ]
    private static let flowBounds = CGRect(x: 0, y: 0, width: 1200, height: 400)
    private static let small = CGSize(width: 700, height: 500)
    private static let large = CGSize(width: 1600, height: 1000)

    /// The canvas point at the centre of a view of `size`.
    private static func centre(_ viewport: CanvasViewport, _ size: CGSize) -> CGPoint {
        viewport.canvasPoint(from: CGPoint(x: size.width / 2, y: size.height / 2))
    }

    // MARK: Viewport math

    @Test("Recentring keeps the zoom and the canvas point at the centre")
    func recentred() {
        let viewport = CanvasViewport(scale: 0.6, offset: CGPoint(x: -40, y: 25))
        let moved = viewport.recentred(from: Self.small, to: Self.large)
        #expect(moved.scale == 0.6)
        let before = Self.centre(viewport, Self.small)
        let after = Self.centre(moved, Self.large)
        #expect(abs(before.x - after.x) < 1e-9 && abs(before.y - after.y) < 1e-9)
    }

    @Test("Recentring from a view with no area leaves the viewport alone")
    func recentredFromNothing() {
        let viewport = CanvasViewport(scale: 0.6, offset: CGPoint(x: -40, y: 25))
        #expect(viewport.recentred(from: .zero, to: Self.large) == viewport)
        #expect(viewport.recentred(from: CGSize(width: 300, height: 0), to: Self.large) == viewport)
    }

    @Test("Shrinking keeps the centre too")
    func recentredShrinking() {
        let viewport = CanvasViewport(scale: 1.5, offset: CGPoint(x: 10, y: -10))
        let moved = viewport.recentred(from: Self.large, to: Self.small)
        let before = Self.centre(viewport, Self.large)
        let after = Self.centre(moved, Self.small)
        #expect(abs(before.x - after.x) < 1e-9 && abs(before.y - after.y) < 1e-9)
    }

    // MARK: State machine

    @Test("Open, then resize: the Flow is fitted again to the new size")
    func openThenResize() {
        var follow = CanvasFitFollow()
        follow.fitted(selection: [])
        #expect(follow.isFollowing)
        let opened = CanvasViewport.fitting(Self.flowBounds, in: Self.small)
        #expect(opened.scale < 1)
        let resized = follow.viewport(afterResize: opened, from: Self.small, to: Self.large, nodes: Self.nodes)
        #expect(resized == CanvasViewport.fitting(Self.flowBounds, in: Self.large))
        #expect(resized.scale > opened.scale)
    }

    @Test("A re-fit on a bigger window still stops at 100% (D-03)")
    func refitCapped() {
        let follow = CanvasFitFollow()
        let huge = CGSize(width: 4000, height: 3000)
        let resized = follow.viewport(afterResize: .identity, from: Self.small, to: huge, nodes: Self.nodes)
        #expect(resized.scale == CanvasGeometry.fitMaxScale)
    }

    @Test("Pan, then resize: the zoom stays and the centre stays at the centre")
    func panThenResize() {
        var follow = CanvasFitFollow()
        follow.fitted(selection: [])
        let panned = CanvasViewport.fitting(Self.flowBounds, in: Self.small).panned(by: CGPoint(x: 120, y: -30))
        follow.userMoved()
        #expect(!follow.isFollowing)
        let resized = follow.viewport(afterResize: panned, from: Self.small, to: Self.large, nodes: Self.nodes)
        #expect(resized.scale == panned.scale)
        let before = Self.centre(panned, Self.small)
        let after = Self.centre(resized, Self.large)
        #expect(abs(before.x - after.x) < 1e-9 && abs(before.y - after.y) < 1e-9)
    }

    @Test("⌘0 after a zoom follows the window again")
    func fitAgainThenResize() {
        var follow = CanvasFitFollow()
        follow.userMoved()
        follow.fitted(selection: ["a"])
        #expect(follow.target == .flow)
        let fitted = CanvasViewport.fitting(Self.flowBounds, in: Self.small)
        let resized = follow.viewport(afterResize: fitted, from: Self.small, to: Self.large, nodes: Self.nodes)
        #expect(resized == CanvasViewport.fitting(Self.flowBounds, in: Self.large))
    }

    @Test("⌘0 on a selection re-fits that selection, not the Flow")
    func selectionFit() {
        var follow = CanvasFitFollow()
        follow.fitted(selection: ["a", "c"])
        #expect(follow.target == .nodes(["a", "c"]))
        let selected = CGRect(x: 0, y: 0, width: 740, height: 216)
        #expect(follow.fitBounds(nodes: Self.nodes) == selected)
        let resized = follow.viewport(afterResize: .identity, from: Self.small, to: Self.large, nodes: Self.nodes)
        #expect(resized == CanvasViewport.fitting(selected, in: Self.large))
    }

    @Test("A followed selection whose nodes are all gone re-fits the Flow")
    func selectionGone() {
        var follow = CanvasFitFollow()
        follow.fitted(selection: ["x", "y"])
        #expect(follow.fitBounds(nodes: Self.nodes) == Self.flowBounds)
    }

    @Test("An empty Flow has nothing to fit: a resize keeps the centre")
    func emptyFlow() {
        let follow = CanvasFitFollow()
        let viewport = CanvasViewport(scale: 1, offset: .zero)
        let resized = follow.viewport(afterResize: viewport, from: Self.small, to: Self.large, nodes: [])
        #expect(resized == viewport.recentred(from: Self.small, to: Self.large))
    }

    @Test("A resize to no area while following keeps the viewport")
    func collapsedView() {
        let follow = CanvasFitFollow()
        let viewport = CanvasViewport.fitting(Self.flowBounds, in: Self.small)
        let resized = follow.viewport(afterResize: viewport, from: Self.small, to: .zero, nodes: Self.nodes)
        #expect(resized.scale == viewport.scale)
    }
}
