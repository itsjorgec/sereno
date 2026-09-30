// DrawnLayerRenderer — ADR 0015 option B: one custom-drawn `CALayer` (Core Graphics) for every node and
// edge, redrawn per frame, culled to the visible rect. Task 2.6 (p1/canvas-drawn) replaces this stub.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    @MainActor
    public final class DrawnLayerRenderer: CanvasRenderer {
        public static let identifier = "drawn"
        public static let displayName = "Single custom-drawn layer"

        public let view: UIView
        public let scene: CanvasScene
        public var viewport: CanvasViewport = .identity

        public init(scene: CanvasScene) {
            self.scene = scene
            view = UIView()
            view.backgroundColor = CanvasPalette.surfaceSunken
        }

        public func hitTest(_: CGPoint) -> CanvasHit {
            .none
        }

        public func setSelection(_: Set<Slug>) {}

        public func moveNode(_: Slug, to _: CGPoint) {}

        public func nodeFrame(_ slug: Slug) -> CGRect? {
            scene.node(slug)?.frame
        }
    }
#endif
