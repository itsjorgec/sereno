// CanvasDragMath — snap, smart alignment guides and the splice hit test of a node drag (DESIGN §5 "Move",
// "Insert between"; `mockups/01-canvas.html` `startNodeDrag`). Pure CoreGraphics, tested on macOS.

import CoreGraphics
import FlowEngine

/// Canvas metrics of the interactions (DESIGN §5), next to `CanvasGeometry`'s drawing metrics.
public enum CanvasInteractionMetrics {
    /// `grid.snap` (DESIGN §2.2).
    public static let snapStep: CGFloat = 8
    /// Alignment guides snap within 6 pt at 100% (scaled by 1/zoom so it is 6 screen points).
    public static let guideThreshold: CGFloat = 6
    /// Guides overhang the aligned pair by this much (canvas points; the mockup's 20).
    public static let guideOverhang: CGFloat = 20
    /// A dragged node's centre within 24 pt of an edge makes it the splice target.
    public static let spliceRadius: CGFloat = 24
    /// A drag starts after 3 screen points of movement.
    public static let dragThreshold: CGFloat = 3
    /// Arrow nudge: 1 pt, ⇧ = 10 pt.
    public static let nudgeSmall: CGFloat = 1
    public static let nudgeLarge: CGFloat = 10
    /// ⌘+/⌘− step.
    public static let zoomStep: CGFloat = 1.2
    /// A valid input port within 80 screen points of the cursor scales 1.3× during a connection drag.
    public static let connectCandidateRadius: CGFloat = 80
    public static let portHoverScale: CGFloat = 1.3
    /// ⌘+wheel: zoom factor per point of scroll translation, `exp(deltaY × k)`. A mouse-wheel notch
    /// (≈ 10–30 pt of translation on Catalyst) moves zoom 1.1–3.4%; ≈ 120 pt of trackpad scroll is ~14%.
    /// Tuned over three hands-on rounds (0.005 → 0.0015 "too fast" → 0.00075 "a bit slow with ⌘+swipe" →
    /// 0.0011). `UIPanGestureRecognizer` does not expose whether a scroll event came from a wheel or a
    /// trackpad, so no per-device normalising is done.
    public static let wheelZoomSensitivity: CGFloat = 0.0011
    /// The most one scroll or pinch event may change zoom (±10%), so a burst of large deltas cannot jump.
    public static let zoomEventLimit: CGFloat = 0.1
    /// Pinch is damped: the applied factor is `scale^0.35` of the recognizer's incremental scale (0.6 → 0.5 →
    /// 0.35 across the hands-on rounds; the trackpad pinch kept feeling faster than ⌘+swipe).
    public static let pinchZoomDamping: CGFloat = 0.35
}

public enum CanvasSnap {
    /// The drag delta adjusted so `anchor + delta` lands on the `step` grid (the mockup snaps the first
    /// picked node's origin; the others keep their relative offsets).
    public static func snappedDelta(
        _ delta: CGVector,
        anchor: CGPoint,
        step: CGFloat = CanvasInteractionMetrics.snapStep
    ) -> CGVector {
        guard step > 0 else { return delta }
        return CGVector(
            dx: ((anchor.x + delta.dx) / step).rounded() * step - anchor.x,
            dy: ((anchor.y + delta.dy) / step).rounded() * step - anchor.y
        )
    }
}

/// One 1 pt accent guide line in canvas points (DESIGN §5).
public struct CanvasGuide: Sendable, Hashable {
    public enum Axis: Sendable, Hashable {
        /// A vertical line at `x == position`.
        case vertical
        /// A horizontal line at `y == position`.
        case horizontal
    }

    public var axis: Axis
    public var position: CGFloat
    /// Extent along the other axis.
    public var start: CGFloat
    public var end: CGFloat

    public init(axis: Axis, position: CGFloat, start: CGFloat, end: CGFloat) {
        self.axis = axis
        self.position = position
        self.start = start
        self.end = end
    }
}

public enum CanvasAlignment {
    private struct Candidate {
        var distance: CGFloat
        var at: CGFloat
        var rect: CGRect
    }

    public struct Result: Sendable, Equatable {
        /// Correction to add to the drag delta so the aligned lines coincide.
        public var adjustment: CGVector
        public var guides: [CanvasGuide]
    }

    /// Smart guides for `moving` (the dragged selection's bounding box, already at its tentative position)
    /// against every static node: left/centre/right and top/middle/bottom lines, the closest line on each
    /// axis within `threshold` wins (DESIGN §5; the mockup's `bestX` / `bestY`).
    public static func align(
        moving: CGRect,
        statics: [CGRect],
        threshold: CGFloat
    ) -> Result {
        let movingX = [moving.minX, moving.midX, moving.maxX]
        let movingY = [moving.minY, moving.midY, moving.maxY]
        var bestX: Candidate?
        var bestY: Candidate?
        for rect in statics {
            for line in [rect.minX, rect.midX, rect.maxX] {
                for value in movingX {
                    let distance = line - value
                    if abs(distance) < threshold, abs(distance) < abs(bestX?.distance ?? .infinity) {
                        bestX = Candidate(distance: distance, at: line, rect: rect)
                    }
                }
            }
            for line in [rect.minY, rect.midY, rect.maxY] {
                for value in movingY {
                    let distance = line - value
                    if abs(distance) < threshold, abs(distance) < abs(bestY?.distance ?? .infinity) {
                        bestY = Candidate(distance: distance, at: line, rect: rect)
                    }
                }
            }
        }
        var guides: [CanvasGuide] = []
        let overhang = CanvasInteractionMetrics.guideOverhang
        if let bestX {
            let shifted = moving.offsetBy(dx: bestX.distance, dy: 0)
            guides.append(CanvasGuide(
                axis: .vertical, position: bestX.at,
                start: min(bestX.rect.minY, shifted.minY) - overhang,
                end: max(bestX.rect.maxY, shifted.maxY) + overhang
            ))
        }
        if let bestY {
            let shifted = moving.offsetBy(dx: 0, dy: bestY.distance)
            guides.append(CanvasGuide(
                axis: .horizontal, position: bestY.at,
                start: min(bestY.rect.minX, shifted.minX) - overhang,
                end: max(bestY.rect.maxX, shifted.maxX) + overhang
            ))
        }
        return Result(adjustment: CGVector(dx: bestX?.distance ?? 0, dy: bestY?.distance ?? 0), guides: guides)
    }

    /// The canvas-point threshold for a zoom: 6 screen points (DESIGN §5 "within 6 pt at 100%").
    public static func threshold(forScale scale: CGFloat) -> CGFloat {
        CanvasInteractionMetrics.guideThreshold / max(scale, CanvasGeometry.zoomMin)
    }
}

public enum CanvasSplice {
    /// The edge a node dragged alone would be spliced into: the nearest edge whose curve passes within
    /// `radius` of `center`, ignoring edges already touching `slug` (DESIGN §5 "Insert between").
    public static func target(
        center: CGPoint,
        slug: Slug,
        edges: [CanvasEdge],
        radius: CGFloat = CanvasInteractionMetrics.spliceRadius
    ) -> Edge? {
        var best: (distance: CGFloat, edge: Edge)?
        for edge in edges where edge.edge.from != slug && edge.edge.to != slug {
            guard edge.bounds.insetBy(dx: -radius, dy: -radius).contains(center) else { continue }
            let distance = distanceToCurve(center, edge)
            if distance < radius, distance < best?.distance ?? .infinity {
                best = (distance, edge.edge)
            }
        }
        return best?.edge
    }

    /// Distance from `point` to the edge's cubic bezier, from 32 line segments along the curve.
    public static func distanceToCurve(_ point: CGPoint, _ edge: CanvasEdge, segments: Int = 32) -> CGFloat {
        var best = CGFloat.infinity
        var previous = edge.start
        for step in 1 ... segments {
            let current = bezierPoint(edge, at: CGFloat(step) / CGFloat(segments))
            best = min(best, distance(point, toSegment: previous, current))
            previous = current
        }
        return best
    }

    /// The point at `param` (0…1) along the edge's bezier.
    public static func bezierPoint(_ edge: CanvasEdge, at param: CGFloat) -> CGPoint {
        let inverse = 1 - param
        let w0 = inverse * inverse * inverse
        let w1 = 3 * inverse * inverse * param
        let w2 = 3 * inverse * param * param
        let w3 = param * param * param
        return CGPoint(
            x: w0 * edge.start.x + w1 * edge.control1.x + w2 * edge.control2.x + w3 * edge.end.x,
            y: w0 * edge.start.y + w1 * edge.control1.y + w2 * edge.control2.y + w3 * edge.end.y
        )
    }

    static func distance(_ point: CGPoint, toSegment start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x, dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let along = min(max(((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared, 0), 1)
        return hypot(point.x - (start.x + along * dx), point.y - (start.y + along * dy))
    }
}

public enum CanvasMarquee {
    /// The canvas rect spanned by two view points under `viewport`.
    public static func canvasRect(from start: CGPoint, to end: CGPoint, viewport: CanvasViewport) -> CGRect {
        let first = viewport.canvasPoint(from: start)
        let second = viewport.canvasPoint(from: end)
        return CGRect(
            x: min(first.x, second.x), y: min(first.y, second.y),
            width: abs(first.x - second.x), height: abs(first.y - second.y)
        )
    }

    /// The selection a marquee produces: nodes intersecting `rect`, added to `base` (⇧ keeps the previous
    /// selection; the mockup's `startMarquee`).
    public static func selection(in rect: CGRect, nodes: [CanvasNode], base: Set<Slug>) -> Set<Slug> {
        var result = base
        for node in nodes where node.frame.intersects(rect) {
            result.insert(node.slug)
        }
        return result
    }
}
