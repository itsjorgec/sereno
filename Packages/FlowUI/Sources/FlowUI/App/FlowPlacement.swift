// FlowPlacement — where a new node lands on the canvas (DESIGN §5 "Add", D-10) and how zoom commands move the
// viewport (DESIGN §5 "Zoom", D-03). Pure functions, UIKit-free, tested on macOS.

import CoreGraphics
import FlowEngine

/// Node placement rules shared by the palette, the tray and paste (DESIGN §5, D-10).
public enum FlowPlacement {
    /// DESIGN §2.2 `grid.snap`.
    static let snap = Double(DesignTokens.Metrics.gridSnap)
    static let nodeWidth = Double(DesignTokens.Metrics.nodeWidth)
    static let nodeHeight = Double(DesignTokens.Metrics.nodeMinHeight)
    /// Clearance kept around an implicitly placed node (`mockups/01-canvas.html` `freePosition`, 16 pt).
    static let clearance = Double(DesignTokens.Spacing.sp4)
    /// Cascade step down-right (`mockups/01-canvas.html` `freePosition`, 32 pt).
    static let cascadeStep = Double(DesignTokens.Spacing.sp7)
    /// ⌘D offset (DESIGN §5 "duplicates offset 24 pt").
    public static let duplicateOffset = Double(DesignTokens.Spacing.sp6)
    static let maxCascadeSteps = 60

    /// The top-left position of a node centred horizontally on `canvasPoint` with its title row under it,
    /// snapped to the 8 pt grid (`mockups/01-canvas.html` `addNode`).
    public static func position(centeredAt canvasPoint: CGPoint) -> Point {
        let x = (Double(canvasPoint.x) - nodeWidth / 2) / snap
        let y = (Double(canvasPoint.y) - nodeHeight / 2) / snap
        return Point(x: x.rounded() * snap, y: y.rounded() * snap)
    }

    /// Whether a node at `position` overlaps (with clearance) any node of `flow`.
    public static func collides(_ position: Point, in flow: Flow) -> Bool {
        flow.actions.contains { other in
            position.x < other.position.x + nodeWidth + clearance
                && position.x + nodeWidth + clearance > other.position.x
                && position.y < other.position.y + nodeHeight + clearance
                && position.y + nodeHeight + clearance > other.position.y
        }
    }

    /// D-10: an implicitly placed node cascades down-right in 32 pt steps to the nearest spot where a 280×56
    /// card does not overlap an existing one.
    public static func freePosition(near position: Point, in flow: Flow) -> Point {
        var candidate = position
        var steps = 0
        while collides(candidate, in: flow), steps < maxCascadeSteps {
            candidate = candidate.offset(dx: cascadeStep, dy: cascadeStep)
            steps += 1
        }
        return candidate
    }

    /// The canvas rect covering every node of `flow` (at the minimum node height); `.null` when empty.
    public static func bounds(of flow: Flow) -> CGRect {
        flow.actions.reduce(CGRect.null) { rect, action in
            rect.union(CGRect(x: action.position.x, y: action.position.y, width: nodeWidth, height: nodeHeight))
        }
    }
}

/// A zoom request from the toolbar menu or a key command (DESIGN §5, §7). The canvas (task 6.2) performs it
/// around the cursor; ``apply(to:contentBounds:viewSize:)`` is the reference behaviour around the view centre.
public enum ZoomCommand: Sendable, Hashable {
    /// ⌘0: fit with 24 pt padding, capped at 100% (D-03).
    case fit
    /// ⌘⇧0.
    case actualSize
    /// ⌘+ (1.2×).
    case zoomIn
    /// ⌘− (1.2×).
    case zoomOut
    /// The toolbar menu's 50% / 200%.
    case scale(CGFloat)

    /// DESIGN §5: ⌘+ / ⌘− step.
    public static let step: CGFloat = 1.2

    /// The viewport after the command, zooming around the centre of a view of `viewSize`.
    public func apply(to viewport: CanvasViewport, contentBounds: CGRect, viewSize: CGSize) -> CanvasViewport {
        let center = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        switch self {
        case .fit:
            return contentBounds.isNull ? viewport : CanvasViewport.fitting(contentBounds, in: viewSize)
        case .actualSize:
            return viewport.zoomed(by: 1 / viewport.scale, around: center)
        case .zoomIn:
            return viewport.zoomed(by: Self.step, around: center)
        case .zoomOut:
            return viewport.zoomed(by: 1 / Self.step, around: center)
        case let .scale(target):
            return viewport.zoomed(by: target / viewport.scale, around: center)
        }
    }
}

/// One zoom request, unique per press so the same command twice is two requests.
public struct ZoomRequest: Sendable, Hashable {
    public let id: Int
    public let command: ZoomCommand
}
