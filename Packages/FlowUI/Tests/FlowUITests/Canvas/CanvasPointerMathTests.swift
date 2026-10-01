// CanvasPointerMathTests — ⌘+wheel and pinch zoom rates, the zoom-independent port hit target and the drag
// decision made from the touch-down point (DESIGN §3, §5; task 6.14a).

import CoreGraphics
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas pointer math")
struct CanvasPointerMathTests {
    // MARK: Zoom rate

    @Test("One mouse-wheel notch with ⌘ moves zoom by a few percent, in the scroll's direction")
    func wheelNotch() {
        // A Catalyst wheel notch is ~10–30 pt of scroll translation.
        let notch = CanvasZoom.wheelZoomFactor(deltaY: 25)
        #expect(notch > 1.03 && notch < 1.05)
        let small = CanvasZoom.wheelZoomFactor(deltaY: 10)
        #expect(small > 1.01 && small < 1.02)
        #expect(abs(CanvasZoom.wheelZoomFactor(deltaY: -25) * notch - 1) < 1e-9)
        #expect(CanvasZoom.wheelZoomFactor(deltaY: 0) == 1)
    }

    @Test("A long trackpad swipe, delivered as many small events, adds up to about one 1.2× step")
    func wheelSwipe() {
        // ~120 pt of two-finger scroll in 4 pt events.
        let total = (0 ..< 30).reduce(CGFloat(1)) { scale, _ in scale * CanvasZoom.wheelZoomFactor(deltaY: 4) }
        #expect(total > 1.15 && total < 1.25)
    }

    @Test("One event never changes zoom by more than ±10%")
    func wheelClamp() {
        #expect(CanvasZoom.wheelZoomFactor(deltaY: 10000) == 1.1)
        #expect(CanvasZoom.wheelZoomFactor(deltaY: -10000) == 0.9)
    }

    @Test("Pinch applies the incremental scale once, damped, and clamped")
    func pinch() {
        #expect(CanvasZoom.pinchZoomFactor(scale: 1) == 1)
        let step = CanvasZoom.pinchZoomFactor(scale: 1.05)
        #expect(step > 1 && step < 1.05)
        #expect(abs(step - pow(1.05, CanvasInteractionMetrics.pinchZoomDamping)) < 1e-9)
        #expect(CanvasZoom.pinchZoomFactor(scale: 3) == 1.1)
        #expect(CanvasZoom.pinchZoomFactor(scale: 0.2) == 0.9)
        #expect(CanvasZoom.pinchZoomFactor(scale: 0) == 1)
    }

    @Test("Wheel zoom stays anchored at the cursor and inside 10–300%")
    func anchoredAndClamped() {
        let cursor = CGPoint(x: 300, y: 200)
        var viewport = CanvasViewport(scale: 1, offset: CGPoint(x: 40, y: -20))
        let anchor = viewport.canvasPoint(from: cursor)
        for _ in 0 ..< 200 {
            viewport = viewport.zoomed(by: CanvasZoom.wheelZoomFactor(deltaY: 50), around: cursor)
        }
        #expect(viewport.scale == CanvasGeometry.zoomMax)
        let after = viewport.viewPoint(from: anchor)
        #expect(abs(after.x - cursor.x) < 1e-6 && abs(after.y - cursor.y) < 1e-6)
        for _ in 0 ..< 400 {
            viewport = viewport.zoomed(by: CanvasZoom.wheelZoomFactor(deltaY: -50), around: cursor)
        }
        #expect(viewport.scale == CanvasGeometry.zoomMin)
    }

    // MARK: Port target

    /// A 280×56 node at (0, 0): input at the top centre, `true` and `false` on the bottom edge.
    private let node = CanvasNode(
        slug: "a",
        name: "",
        subtitle: "",
        type: .delay,
        frame: CGRect(x: 0, y: 0, width: 280, height: 56),
        inputPort: CGPoint(x: 140, y: 0),
        outputPorts: [.true: CGPoint(x: 112, y: 56), .false: CGPoint(x: 168, y: 56)]
    )

    /// The port hit `offset` *view* points from `center` at `scale`.
    private func hit(_ center: CGPoint, offset: CGVector, scale: CGFloat) -> CanvasPortHit.Port? {
        let viewport = CanvasViewport(scale: scale, offset: CGPoint(x: 37, y: 11))
        let viewCenter = viewport.viewPoint(from: center)
        let touch = CGPoint(x: viewCenter.x + offset.dx, y: viewCenter.y + offset.dy)
        return CanvasPortHit.port(of: node, at: viewport.canvasPoint(from: touch), scale: scale)?.port
    }

    @Test("The port target is 24 pt at 100% and never shrinks on screen when zoomed out")
    func targetSize() {
        #expect(CanvasPortHit.halfSize(scale: 1) == 12)
        #expect(CanvasPortHit.halfSize(scale: 2) == 12) // grows with the ring
        #expect(CanvasPortHit.halfSize(scale: 0.5) * 0.5 == 14) // 28 view pt
        #expect(CanvasPortHit.halfSize(scale: 0.1) * 0.1 == 14)
    }

    @Test("A touch 10 pt from an output port's centre hits it at 100% and at 50%", arguments: [1.0, 0.5])
    func tenPointsAway(scale: CGFloat) {
        let next = CGPoint(x: 112, y: 56)
        #expect(hit(next, offset: CGVector(dx: 0, dy: 10), scale: scale) == .output(.true)) // below the card
        #expect(hit(next, offset: CGVector(dx: -10, dy: 0), scale: scale) == .output(.true)) // along the edge
        #expect(hit(next, offset: CGVector(dx: 6, dy: 8), scale: scale) == .output(.true)) // diagonal, 10 pt
        #expect(hit(next, offset: CGVector(dx: 0, dy: -10), scale: scale) == .output(.true)) // into the card
        #expect(hit(CGPoint(x: 140, y: 0), offset: CGVector(dx: 0, dy: -10), scale: scale) == .input)
    }

    @Test("Overlapping targets go to the nearest port")
    func nearest() {
        // At 50% the 56 pt pitch is 28 view pt: each half belongs to its own port.
        #expect(hit(CGPoint(x: 140, y: 56), offset: CGVector(dx: -2, dy: 4), scale: 0.5) == .output(.true))
        #expect(hit(CGPoint(x: 140, y: 56), offset: CGVector(dx: 2, dy: 4), scale: 0.5) == .output(.false))
    }

    @Test("The card keeps a body to grab: the middle of the node is never a port, even at 10%")
    func cardBody() {
        for scale: CGFloat in [1, 0.5, 0.25, 0.1] {
            #expect(CanvasPortHit.port(of: node, at: CGPoint(x: 140, y: 28), scale: scale) == nil)
            #expect(CanvasPortHit.port(of: node, at: CGPoint(x: 20, y: 28), scale: scale) == nil)
        }
        #expect(CanvasPortHit.port(of: node, at: CGPoint(x: 112, y: 100), scale: 1) == nil)
    }

    @Test("A revealed error port is a target; an absent one is not")
    func errorPort() {
        let error = CGPoint(x: 256, y: 56)
        #expect(CanvasPortHit.port(of: node, at: CGPoint(x: 256, y: 60), scale: 1) == nil)
        #expect(CanvasPortHit.port(of: node, at: CGPoint(x: 256, y: 60), scale: 1, errorPort: error)?.port
            == .output(.error))
    }

    // MARK: Drag decision

    @Test("A drag starting 10 pt from a port connects and never becomes a marquee", arguments: [1.0, 0.5])
    func portDragNeverMarquee(scale: CGFloat) {
        let port = hit(CGPoint(x: 112, y: 56), offset: CGVector(dx: 0, dy: 10), scale: scale)
        #expect(port == .output(.true))
        let start: CanvasDragIntent.Start = port == nil ? .empty : .outputPort
        for shift in [false, true] {
            let intent = CanvasDragIntent.decide(start: start, spaceDown: false, middleButton: false, shift: shift)
            #expect(intent == .connect)
        }
    }

    @Test("Space or the middle button pans from anywhere; otherwise node → move, ⇧node/empty → marquee")
    func dragIntent() {
        let starts: [CanvasDragIntent.Start] = [.outputPort, .inputPort, .node, .empty]
        for start in starts {
            #expect(CanvasDragIntent.decide(start: start, spaceDown: true, middleButton: false, shift: false) == .pan)
            #expect(CanvasDragIntent.decide(start: start, spaceDown: false, middleButton: true, shift: true) == .pan)
        }
        #expect(CanvasDragIntent.decide(start: .node, spaceDown: false, middleButton: false, shift: false) == .moveNode)
        #expect(CanvasDragIntent.decide(start: .node, spaceDown: false, middleButton: false, shift: true) == .marquee)
        #expect(CanvasDragIntent.decide(start: .empty, spaceDown: false, middleButton: false, shift: false) == .marquee)
        #expect(CanvasDragIntent.decide(start: .inputPort, spaceDown: false, middleButton: false, shift: false)
            == .ignore)
    }
}
