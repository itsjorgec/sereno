// CanvasPortHitMath — the port hit target and what a primary-button drag does from where it started
// (DESIGN §3 "24 px hit target", §5 "Connect"; ADR 0015: answered from current geometry, never
// `CALayer.hitTest`). Pure, tested on macOS.

import CoreGraphics
import FlowEngine

public enum CanvasPortHit {
    /// A port of one node, without the node (the renderer adds the slug).
    public enum Port: Sendable, Hashable {
        case input
        case output(FlowEngine.Port)
    }

    /// The port target in *view* points: DESIGN §3's 24 pt, widened to 28 pt below 100% where the drawn
    /// ring is smaller than 10 pt.
    public static func viewTarget(scale: CGFloat) -> CGFloat {
        scale < 1 ? 28 : CanvasGeometry.portHitSize
    }

    /// Half the square port target in *canvas* points at `scale`: never smaller than the 24 pt canvas
    /// target (so it grows with the ring when zoomed in) nor than `viewTarget` on screen (so it does not
    /// shrink when zoomed out).
    public static func halfSize(scale: CGFloat) -> CGFloat {
        max(CanvasGeometry.portHitSize, viewTarget(scale: scale) / max(scale, CanvasGeometry.zoomMin)) / 2
    }

    /// How far into the card (canvas points, from the port's edge) a port target reaches: the full target
    /// up to 40% of the card's height, so the card keeps a body to grab at any zoom (and everywhere outside
    /// the port columns).
    static func insetLimit(frame: CGRect, half: CGFloat) -> CGFloat {
        min(half, max(CanvasGeometry.portHitSize / 2, frame.height * 0.4))
    }

    /// The port of `node` whose target contains `point` (canvas), the nearest one when targets overlap,
    /// with its distance. `errorPort` is the revealed `error` port's centre when it is live (hover or
    /// selection, DESIGN §3) and not already in `outputPorts`.
    public static func port(
        of node: CanvasNode,
        at point: CGPoint,
        scale: CGFloat,
        errorPort: CGPoint? = nil
    ) -> (port: Port, distance: CGFloat)? {
        let half = halfSize(scale: scale)
        let inset = insetLimit(frame: node.frame, half: half)
        let inside = node.frame.contains(point)
        func distance(to center: CGPoint) -> CGFloat? {
            let dx = abs(center.x - point.x), dy = abs(center.y - point.y)
            guard dx <= half, dy <= (inside ? inset : half) else { return nil }
            return hypot(dx, dy)
        }
        var best: (port: Port, distance: CGFloat)?
        func consider(_ port: Port, _ center: CGPoint) {
            if let found = distance(to: center), found < best?.distance ?? .infinity {
                best = (port, found)
            }
        }
        if let input = node.inputPort {
            consider(.input, input)
        }
        for (port, center) in node.outputPorts.sorted(by: { $0.value.x < $1.value.x }) {
            consider(.output(port), center)
        }
        if let errorPort, node.outputPorts[.error] == nil {
            consider(.output(.error), errorPort)
        }
        return best
    }
}

/// What a primary-button drag does, decided once from the touch-down point (DESIGN §5): space held or the
/// middle button → pan; an output port → connect; a node → move (⇧ → marquee); anything else → marquee.
public enum CanvasDragIntent: Sendable, Hashable {
    /// What is under the touch-down point.
    public enum Start: Sendable, Hashable {
        case outputPort
        case inputPort
        case node
        case empty
    }

    case pan
    case connect
    case moveNode
    case marquee
    /// A drag from an input port does nothing (connections start at outputs).
    case ignore

    public static func decide(start: Start, spaceDown: Bool, middleButton: Bool, shift: Bool) -> Self {
        if spaceDown || middleButton {
            return .pan
        }
        switch start {
        case .outputPort:
            return .connect
        case .inputPort:
            return .ignore
        case .node:
            return shift ? .marquee : .moveNode
        case .empty:
            return .marquee
        }
    }
}
