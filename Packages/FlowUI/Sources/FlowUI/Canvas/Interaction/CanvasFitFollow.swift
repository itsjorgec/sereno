// CanvasFitFollow — whether the canvas still follows its last fit (D-126). The fit made when a Flow opens, and
// every ⌘0, is provisional: until the user zooms or pans, a change in the canvas's size fits again with the same
// rule (`CanvasViewport.fitting`, capped at 100%, D-03). Once the user has moved the view, a resize keeps the zoom
// and the canvas point at the centre. Pure, so `swift test` covers the state machine and the math.

import CoreGraphics
import FlowEngine

public struct CanvasFitFollow: Sendable, Equatable {
    /// What the last fit framed.
    public enum Target: Sendable, Equatable {
        /// The whole Flow (the opening fit, ⌘0 with at most one node selected).
        case flow
        /// ⌘0 with more than one node selected: those nodes.
        case nodes(Set<Slug>)
    }

    /// The fit being followed; `nil` once the user has zoomed or panned.
    public private(set) var target: Target?

    /// A canvas starts following: its first layout fits the Flow (`CanvasController.canvasAreaDidResize`).
    public init(target: Target? = .flow) {
        self.target = target
    }

    public var isFollowing: Bool {
        target != nil
    }

    /// A fit was made (the opening fit, ⌘0, Fit in the zoom menu) with this selection; `CanvasZoom.fitBounds`
    /// frames the selection only when it has more than one node.
    public mutating func fitted(selection: Set<Slug>) {
        target = selection.count > 1 ? .nodes(selection) : .flow
    }

    /// The user zoomed or panned (scroll, pinch, ⌘+wheel, drag-pan, ⌘+ / ⌘−, ⌘⇧0, a toolbar zoom, a minimap
    /// jump, centring on a node): resizes stop fitting.
    public mutating func userMoved() {
        target = nil
    }

    /// The bounds the followed fit frames among `nodes`: the remembered nodes still on the canvas, else the Flow.
    public func fitBounds(nodes: [CanvasNode]) -> CGRect? {
        guard let target else { return nil }
        switch target {
        case .flow:
            return CanvasZoom.fitBounds(nodes: nodes, selection: [])
        case let .nodes(slugs):
            let kept = nodes.filter { slugs.contains($0.slug) }
            return CanvasZoom.fitBounds(nodes: kept.isEmpty ? nodes : kept, selection: [])
        }
    }

    /// The viewport after the canvas went from `oldSize` to `newSize`: fitted again while following (and there
    /// is something to fit), else the same zoom about the same centre.
    public func viewport(
        afterResize current: CanvasViewport,
        from oldSize: CGSize,
        to newSize: CGSize,
        nodes: [CanvasNode]
    ) -> CanvasViewport {
        if newSize.width > 0, newSize.height > 0, let bounds = fitBounds(nodes: nodes) {
            return .fitting(bounds, in: newSize)
        }
        return current.recentred(from: oldSize, to: newSize)
    }
}
