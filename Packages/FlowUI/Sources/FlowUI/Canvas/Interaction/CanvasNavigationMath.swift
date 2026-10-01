// CanvasNavigationMath — keyboard navigation (⇥/⇧⇥, ⌘↑/⌘↓), zoom steps, fit targets, level-of-detail
// crossings and the minimap projection (DESIGN §5, §7; ADR 0015). Pure, tested on macOS.

import CoreGraphics
import FlowEngine

public enum CanvasNavigation {
    /// ⇥ / ⇧⇥: the next or previous node in `FlowGraph.topologicalOrder()`, wrapping; the first node when
    /// nothing in `order` is selected (DESIGN §7; the mockup's `walk`).
    public static func step(from selection: Set<Slug>, in order: [Slug], forward: Bool) -> Slug? {
        guard !order.isEmpty else { return nil }
        let current = order.firstIndex { selection.contains($0) }
        guard let current else { return forward ? order.first : order.last }
        let count = order.count
        return order[(current + (forward ? 1 : -1) + count) % count]
    }

    /// ⌘↑ / ⌘↓: the nearest upstream (first predecessor) or downstream (first successor) action of the
    /// selection's first node in graph order (DESIGN §7; the mockup's `jump`).
    public static func jump(from selection: Set<Slug>, in flow: Flow, upstream: Bool) -> Slug? {
        let graph = flow.graph
        guard let current = graph.topologicalOrder().first(where: { selection.contains($0) }) else { return nil }
        let candidates = upstream ? graph.predecessors(of: current) : graph.successors(of: current)
        return candidates.first { graph.action($0) != nil }
    }

    /// The arrow-key nudge (DESIGN §5: 1 pt, ⇧ = 10 pt).
    public static func nudge(dx: Int, dy: Int, large: Bool) -> CGVector {
        let step = large ? CanvasInteractionMetrics.nudgeLarge : CanvasInteractionMetrics.nudgeSmall
        return CGVector(dx: CGFloat(dx) * step, dy: CGFloat(dy) * step)
    }
}

public enum CanvasZoom {
    /// ⌘+ / ⌘−: 1.2× steps, clamped to 10–300% (DESIGN §5).
    public static func stepped(_ scale: CGFloat, zoomIn: Bool) -> CGFloat {
        let factor = zoomIn ? CanvasInteractionMetrics.zoomStep : 1 / CanvasInteractionMetrics.zoomStep
        return clamp(scale * factor)
    }

    /// ⌘+wheel: the zoom factor for one scroll event of vertical translation `deltaY` (view points;
    /// positive — content dragged down, wheel rolled up — zooms in), `exp(deltaY × k)` clamped to
    /// [0.9, 1.1] per event (DESIGN §5).
    public static func wheelZoomFactor(deltaY: CGFloat) -> CGFloat {
        limited(exp(deltaY * CanvasInteractionMetrics.wheelZoomSensitivity))
    }

    /// Pinch: the factor for one event from the recognizer's *incremental* scale (the caller resets
    /// `scale` to 1 after each event), damped and clamped like the wheel.
    public static func pinchZoomFactor(scale: CGFloat) -> CGFloat {
        guard scale > 0, scale.isFinite else { return 1 }
        return limited(pow(scale, CanvasInteractionMetrics.pinchZoomDamping))
    }

    private static func limited(_ factor: CGFloat) -> CGFloat {
        let limit = CanvasInteractionMetrics.zoomEventLimit
        return min(max(factor, 1 - limit), 1 + limit)
    }

    public static func clamp(_ scale: CGFloat) -> CGFloat {
        min(max(scale, CanvasGeometry.zoomMin), CanvasGeometry.zoomMax)
    }

    /// The viewport at `scale` keeping the view point `anchor` fixed (zoom around the cursor or the centre).
    public static func viewport(_ viewport: CanvasViewport, scale: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        viewport.zoomed(by: clamp(scale) / viewport.scale, around: anchor)
    }

    /// The viewport centring `canvasPoint` in a view of `size` at `scale`.
    public static func centered(on canvasPoint: CGPoint, scale: CGFloat, in size: CGSize) -> CanvasViewport {
        CanvasViewport(
            scale: scale,
            offset: CGPoint(x: size.width / 2 - canvasPoint.x * scale, y: size.height / 2 - canvasPoint.y * scale)
        )
    }

    /// ⌘0 fits the selection when more than one node is selected, else the whole Flow (the mockup's `fit`).
    public static func fitBounds(nodes: [CanvasNode], selection: Set<Slug>) -> CGRect? {
        let picked = selection.count > 1 ? nodes.filter { selection.contains($0.slug) } : nodes
        guard let first = picked.first else { return nil }
        return picked.dropFirst().reduce(first.frame) { $0.union($1.frame) }
    }

    /// Interpolates two viewports for the 240 ms fit animation with `ease` (DESIGN §2.3), in scale space
    /// so the anchor-free animation feels linear.
    public static func interpolate(_ from: CanvasViewport, _ to: CanvasViewport, progress: CGFloat) -> CanvasViewport {
        let amount = min(max(progress, 0), 1)
        return CanvasViewport(
            scale: from.scale + (to.scale - from.scale) * amount,
            offset: CGPoint(
                x: from.offset.x + (to.offset.x - from.offset.x) * amount,
                y: from.offset.y + (to.offset.y - from.offset.y) * amount
            )
        )
    }

    /// The easing curve (DESIGN §2.3 `ease`, `cubic-bezier(0.2, 0.8, 0.2, 1)`) evaluated at `time` 0…1, by
    /// bisection on x.
    public static func ease(
        _ time: CGFloat,
        curve: DesignTokens.Motion.EasingCurve = DesignTokens.Motion.ease
    ) -> CGFloat {
        let target = min(max(time, 0), 1)
        func bezier(_ param: CGFloat, _ p1: CGFloat, _ p2: CGFloat) -> CGFloat {
            let inverse = 1 - param
            return 3 * inverse * inverse * param * p1 + 3 * inverse * param * param * p2 + param * param * param
        }
        var low: CGFloat = 0, high: CGFloat = 1, param = target
        for _ in 0 ..< 24 {
            param = (low + high) / 2
            if bezier(param, curve.x1, curve.x2) < target {
                low = param
            } else {
                high = param
            }
        }
        return bezier(param, curve.y1, curve.y2)
    }
}

/// Level-of-detail (ADR 0015 binding): below `threshold` zoom nodes draw no text and no port labels.
public enum CanvasLevelOfDetail {
    public static func isDetailed(scale: CGFloat, threshold: CGFloat) -> Bool {
        scale >= threshold
    }

    /// The new detail state when a zoom from `old` to `new` crosses `threshold`, else `nil` — the switch
    /// happens once per crossing, not per frame.
    public static func crossing(from old: CGFloat, to new: CGFloat, threshold: CGFloat) -> Bool? {
        let before = isDetailed(scale: old, threshold: threshold)
        let after = isDetailed(scale: new, threshold: threshold)
        return before == after ? nil : after
    }

    /// The order a chunked pass visits nodes: visible first (in index order), then the rest, each once.
    public static func passOrder(count: Int, visible: [Int]) -> [Int] {
        var seen = Set<Int>()
        var order: [Int] = []
        order.reserveCapacity(count)
        for index in visible where index >= 0 && index < count && seen.insert(index).inserted {
            order.append(index)
        }
        for index in 0 ..< count where !seen.contains(index) {
            order.append(index)
        }
        return order
    }

    /// Splits `order` into chunks of `size` (one per frame, like the text rescale pass).
    public static func chunks(_ order: [Int], size: Int) -> [[Int]] {
        let size = max(size, 1)
        return stride(from: 0, to: order.count, by: size).map { Array(order[$0 ..< min($0 + size, order.count)]) }
    }
}

/// The minimap's canvas → minimap mapping (DESIGN §5 #8; the mockup's `mmTransform`): the union of the
/// content and the visible rect, fitted into the 180×120 map with 10 pt padding each side.
public struct MinimapProjection: Sendable, Equatable {
    public static let size = CGSize(width: 180, height: 120)
    public static let padding: CGFloat = 20

    public var scale: CGFloat
    public var offset: CGPoint
    /// The visible canvas rect, in minimap points.
    public var viewportRect: CGRect

    public init(content: CGRect, visible: CGRect, size: CGSize = MinimapProjection.size) {
        let base = content.isNull || content.isEmpty ? visible : content
        let union = base.union(visible)
        let width = max(union.width, 1), height = max(union.height, 1)
        let scale = min((size.width - Self.padding) / width, (size.height - Self.padding) / height)
        self.scale = scale
        offset = CGPoint(
            x: (size.width - width * scale) / 2 - union.minX * scale,
            y: (size.height - height * scale) / 2 - union.minY * scale
        )
        viewportRect = CGRect(
            x: offset.x + visible.minX * scale,
            y: offset.y + visible.minY * scale,
            width: visible.width * scale,
            height: visible.height * scale
        )
    }

    public func mapPoint(_ canvasPoint: CGPoint) -> CGPoint {
        CGPoint(x: offset.x + canvasPoint.x * scale, y: offset.y + canvasPoint.y * scale)
    }

    public func mapRect(_ canvasRect: CGRect) -> CGRect {
        CGRect(
            origin: mapPoint(canvasRect.origin),
            size: CGSize(width: max(canvasRect.width * scale, 2), height: max(canvasRect.height * scale, 1.5))
        )
    }

    public func canvasPoint(_ minimapPoint: CGPoint) -> CGPoint {
        CGPoint(x: (minimapPoint.x - offset.x) / scale, y: (minimapPoint.y - offset.y) / scale)
    }

    /// The minimap is hidden when the canvas is narrower than 600 pt or the option is off (DESIGN §5).
    public static func isVisible(canvasWidth: CGFloat, option: Bool) -> Bool {
        option && canvasWidth >= 600
    }
}
