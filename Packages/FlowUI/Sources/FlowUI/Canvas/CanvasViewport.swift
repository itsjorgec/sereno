// CanvasViewport — the pan/zoom state shared by every renderer (DESIGN §5: zoom around the cursor, 10–300%,
// fit capped at 100%).

import CoreGraphics

/// Maps canvas points to view points: `view = canvas * scale + offset`.
public struct CanvasViewport: Sendable, Hashable {
    public var scale: CGFloat
    public var offset: CGPoint

    public init(scale: CGFloat = 1, offset: CGPoint = .zero) {
        self.scale = scale
        self.offset = offset
    }

    public static let identity = CanvasViewport()

    /// Canvas → view.
    public var transform: CGAffineTransform {
        CGAffineTransform(translationX: offset.x, y: offset.y).scaledBy(x: scale, y: scale)
    }

    public func viewPoint(from canvasPoint: CGPoint) -> CGPoint {
        CGPoint(x: canvasPoint.x * scale + offset.x, y: canvasPoint.y * scale + offset.y)
    }

    public func canvasPoint(from viewPoint: CGPoint) -> CGPoint {
        CGPoint(x: (viewPoint.x - offset.x) / scale, y: (viewPoint.y - offset.y) / scale)
    }

    /// The canvas rect visible through a view of `viewBounds`.
    public func visibleCanvasRect(in viewBounds: CGRect) -> CGRect {
        viewBounds.applying(transform.inverted())
    }

    /// Panned by a view-space delta.
    public func panned(by delta: CGPoint) -> CanvasViewport {
        CanvasViewport(scale: scale, offset: CGPoint(x: offset.x + delta.x, y: offset.y + delta.y))
    }

    /// Zoomed by `factor` around `anchor` (a view point), clamped to DESIGN §5's 10–300%.
    public func zoomed(by factor: CGFloat, around anchor: CGPoint) -> CanvasViewport {
        let target = min(max(scale * factor, CanvasGeometry.zoomMin), CanvasGeometry.zoomMax)
        let canvasAnchor = canvasPoint(from: anchor)
        let offset = CGPoint(x: anchor.x - canvasAnchor.x * target, y: anchor.y - canvasAnchor.y * target)
        return CanvasViewport(scale: target, offset: offset)
    }

    /// The same zoom after the view went from `oldSize` to `newSize`, with the canvas point that was at the old
    /// view's centre at the new view's centre (D-126). An old size without area has no centre: unchanged.
    public func recentred(from oldSize: CGSize, to newSize: CGSize) -> CanvasViewport {
        guard oldSize.width > 0, oldSize.height > 0 else { return self }
        return panned(by: CGPoint(x: (newSize.width - oldSize.width) / 2, y: (newSize.height - oldSize.height) / 2))
    }

    /// Fit `bounds` inside `viewSize` with 24 pt padding, never above 100% (DESIGN §5, D-03).
    public static func fitting(_ bounds: CGRect, in viewSize: CGSize) -> CanvasViewport {
        guard bounds.width > 0, bounds.height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return .identity
        }
        let padding = CanvasGeometry.fitPadding
        let available = CGSize(width: viewSize.width - 2 * padding, height: viewSize.height - 2 * padding)
        let scale = min(
            max(min(available.width / bounds.width, available.height / bounds.height), CanvasGeometry.zoomMin),
            CanvasGeometry.fitMaxScale
        )
        let offset = CGPoint(
            x: (viewSize.width - bounds.width * scale) / 2 - bounds.minX * scale,
            y: (viewSize.height - bounds.height * scale) / 2 - bounds.minY * scale
        )
        return CanvasViewport(scale: scale, offset: offset)
    }
}
