// CanvasGeometry — the metrics the canvas lays nodes and edges out with (DESIGN §2.2, §3, §4; ADR 0015).
//
// Pure CoreGraphics so the geometry is unit-tested by `swift test` on a plain macOS host; nothing here
// touches UIKit.

import CoreGraphics
import FlowEngine

/// Canvas metrics from DESIGN §2.2 plus the node/edge construction rules of DESIGN §3–§4.
public enum CanvasGeometry {
    /// `node.w` — every node is 280 pt wide.
    public static let nodeWidth: CGFloat = 280
    /// `node.minH` — the height of a node with a name and a subtitle and no footer.
    public static let nodeMinHeight: CGFloat = 56
    /// Extra height when the node shows a footer line (note, last error, "Flow return").
    public static let nodeFooterHeight: CGFloat = 20
    /// `node.stripeW` — the category stripe on the left edge.
    public static let nodeStripeWidth: CGFloat = 4
    /// `r.node` — corner radius.
    public static let nodeCornerRadius: CGFloat = 10
    /// The 26×26 icon tile.
    public static let iconTileSize: CGFloat = 26
    /// Header padding left and right of the node's content, and the gap between its parts (`node.css`).
    public static let nodePaddingX: CGFloat = 12
    public static let nodeGap: CGFloat = 8
    /// Where the name and the subtitle start: stripe, padding, icon tile, gap.
    public static let titleLeft: CGFloat = nodeStripeWidth + nodePaddingX + iconTileSize + nodeGap
    /// The run-duration label at the right end of the subtitle line (DESIGN §9).
    public static let durationLabelWidth: CGFloat = 64
    /// What the duration label and its gap take from the subtitle line while a run is shown.
    public static let durationReserve: CGFloat = durationLabelWidth + nodeGap

    /// The subtitle line's width: what `NodeLayer` draws in and what `CanvasSubtitles` fits to (D-93).
    public static func subtitleWidth(withDuration: Bool) -> CGFloat {
        nodeWidth - nodePaddingX - titleLeft - (withDuration ? durationReserve : 0)
    }

    /// `port.size` / `port.hit` — the drawn ring and the hit target.
    public static let portSize: CGFloat = 10
    public static let portHitSize: CGFloat = 24
    /// Output ports on one node are 56 pt apart (DESIGN §3).
    public static let outputPortPitch: CGFloat = 56
    /// Inset of the `error` port from the node's right edge (rightmost port, DESIGN §3).
    public static let errorPortInset: CGFloat = 24
    /// `edge.w` and the 14 pt hit path (DESIGN §4).
    public static let edgeWidth: CGFloat = 2
    public static let edgeHitWidth: CGFloat = 14
    /// The selected edge: `accent` like hover, one point heavier so the two read apart (task 6.14e).
    public static let selectedEdgeWidth: CGFloat = 3
    /// `grid.dot` — background dot pitch.
    public static let gridDotPitch: CGFloat = 24
    /// `zoom.min` / `zoom.max` (DESIGN §5).
    public static let zoomMin: CGFloat = 0.10
    public static let zoomMax: CGFloat = 3.00
    /// Fit-to-screen padding and cap (DESIGN §5, D-03).
    public static let fitPadding: CGFloat = 24
    public static let fitMaxScale: CGFloat = 1.0

    /// Bezier control offset for an edge from `start` (an output port) to `end` (an input port): vertical
    /// tangents, `clamp(|dy|/2, 40, 120)`, and a 60 pt minimum when the target is above the source so the
    /// curve becomes an S (DESIGN §4).
    public static func edgeControlOffset(from start: CGPoint, to end: CGPoint) -> CGFloat {
        let dy = end.y - start.y
        let clamped = min(max(abs(dy) / 2, 40), 120)
        return dy < 0 ? max(clamped, 60) : clamped
    }

    /// The two control points of the edge bezier (DESIGN §4).
    public static func edgeControlPoints(from start: CGPoint, to end: CGPoint) -> (CGPoint, CGPoint) {
        let offset = edgeControlOffset(from: start, to: end)
        return (CGPoint(x: start.x, y: start.y + offset), CGPoint(x: end.x, y: end.y - offset))
    }

    /// The node frame for an action at `position` (its top-left corner in canvas points).
    public static func nodeFrame(at position: Point, hasFooter: Bool) -> CGRect {
        CGRect(
            x: position.x,
            y: position.y,
            width: nodeWidth,
            height: nodeMinHeight + (hasFooter ? nodeFooterHeight : 0)
        )
    }

    /// Output-port centres along the bottom edge of `frame`: the regular ports centred and 56 pt apart, the
    /// `error` port at the right (DESIGN §3).
    public static func outputPortCenters(for ports: [FlowEngine.Port], in frame: CGRect) -> [FlowEngine.Port: CGPoint] {
        var centers: [FlowEngine.Port: CGPoint] = [:]
        let regular = ports.filter { $0 != .error }
        let span = CGFloat(max(regular.count - 1, 0)) * outputPortPitch
        for (index, port) in regular.enumerated() {
            let x = frame.midX - span / 2 + CGFloat(index) * outputPortPitch
            centers[port] = CGPoint(x: x, y: frame.maxY)
        }
        if ports.contains(.error) {
            centers[.error] = CGPoint(x: frame.maxX - errorPortInset, y: frame.maxY)
        }
        return centers
    }

    /// The input-port centre: top centre of `frame` (DESIGN §3).
    public static func inputPortCenter(in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.minY)
    }
}
