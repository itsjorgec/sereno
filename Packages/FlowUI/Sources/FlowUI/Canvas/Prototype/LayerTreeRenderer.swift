// LayerTreeRenderer — ADR 0015 option A: one `CALayer` per node, `CAShapeLayer` edges, pan/zoom by
// transforming a container layer. Task 2.5 (p1/canvas-layers) replaces this stub.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    @MainActor
    public final class LayerTreeRenderer: CanvasRenderer {
        public static let identifier = "layers"
        public static let displayName = "CALayer per node"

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
