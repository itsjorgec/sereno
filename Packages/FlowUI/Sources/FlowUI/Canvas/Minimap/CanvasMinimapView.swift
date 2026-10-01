// CanvasMinimapView — the bottom-right 180×120 viewport thumbnail (DESIGN §5, §12 #8; the mockup's
// `drawMinimap`): node rects by category and the visible rect; click jumps, drag moves the viewport.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// Cheap by construction: node rects are one `CAShapeLayer` per category whose path is built in canvas
    /// points once per scene and placed by a layer transform, so a pan or zoom only sets two transforms and
    /// one frame — no path rebuild per frame.
    @MainActor
    final class CanvasMinimapView: UIView {
        /// Called with the canvas point to centre the viewport on (click and drag).
        var onJump: ((CGPoint) -> Void)?

        private let content = CALayer()
        private var categoryLayers: [ActionCategory: CAShapeLayer] = [:]
        private let viewportLayer = CAShapeLayer()
        private var contentBounds: CGRect = .null
        private var projection: MinimapProjection?

        override init(frame: CGRect) {
            super.init(frame: frame)
            setUp()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            setUp()
        }

        private func setUp() {
            layer.cornerRadius = DesignTokens.Radius.panel
            layer.borderWidth = 1
            layer.shadowOffset = CGSize(width: 0, height: 8)
            layer.shadowRadius = 12
            clipsToBounds = false
            content.masksToBounds = true
            content.cornerRadius = DesignTokens.Radius.panel
            layer.addSublayer(content)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for category in ActionCategory.allCases {
                let shape = CAShapeLayer()
                shape.anchorPoint = .zero
                shape.opacity = 0.65
                content.addSublayer(shape)
                categoryLayers[category] = shape
            }
            viewportLayer.lineWidth = 1
            content.addSublayer(viewportLayer)
            CATransaction.commit()
            isAccessibilityElement = true
            accessibilityLabel = "Minimap"
            accessibilityTraits = .adjustable
            applyColors()
            let restyle: (CanvasMinimapView, UITraitCollection) -> Void = { view, _ in view.applyColors() }
            registerForTraitChanges([UITraitUserInterfaceStyle.self], handler: restyle)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
            pan.maximumNumberOfTouches = 1
            addGestureRecognizer(pan)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
        }

        private func applyColors() {
            let traits = traitCollection
            func resolve(_ color: UIColor) -> CGColor {
                color.resolvedColor(with: traits).cgColor
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.backgroundColor = resolve(CanvasPalette.surfaceRaised)
            layer.borderColor = resolve(CanvasPalette.border)
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = traits.userInterfaceStyle == .dark ? 0.5 : 0.14
            for (category, shape) in categoryLayers {
                shape.fillColor = resolve(CanvasPalette.category(category))
            }
            viewportLayer.strokeColor = resolve(CanvasPalette.accent)
            viewportLayer.fillColor = resolve(CanvasPalette.accentSoft)
            CATransaction.commit()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.frame = bounds
            CATransaction.commit()
        }

        /// Rebuilds the node paths (once per scene change).
        func setNodes(_ nodes: [CanvasNode]) {
            var paths: [ActionCategory: CGMutablePath] = [:]
            var union = CGRect.null
            for node in nodes {
                let path = paths[node.category] ?? CGMutablePath()
                path.addRect(node.frame)
                paths[node.category] = path
                union = union.union(node.frame)
            }
            contentBounds = union
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (category, shape) in categoryLayers {
                shape.path = paths[category]
            }
            CATransaction.commit()
        }

        /// Re-projects for the visible canvas rect (every viewport change).
        func setVisibleRect(_ visible: CGRect) {
            let projection = MinimapProjection(content: contentBounds, visible: visible, size: bounds.size)
            self.projection = projection
            let transform = CGAffineTransform(translationX: projection.offset.x, y: projection.offset.y)
                .scaledBy(x: projection.scale, y: projection.scale)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for shape in categoryLayers.values {
                shape.setAffineTransform(transform)
            }
            viewportLayer.path = CGPath(rect: projection.viewportRect.insetBy(dx: 0.5, dy: 0.5), transform: nil)
            CATransaction.commit()
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            jump(to: gesture.location(in: self))
        }

        /// The drag keeps the projection it started with (the mockup's `mmTransform` at pointerdown), so the
        /// map does not rescale under the cursor while the viewport moves.
        @objc private func handleDrag(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                dragProjection = projection
                jump(to: gesture.location(in: self))
            case .changed:
                jump(to: gesture.location(in: self))
            default:
                dragProjection = nil
            }
        }

        private var dragProjection: MinimapProjection?

        private func jump(to point: CGPoint) {
            guard let projection = dragProjection ?? projection else { return }
            onJump?(projection.canvasPoint(point))
        }
    }
#endif
