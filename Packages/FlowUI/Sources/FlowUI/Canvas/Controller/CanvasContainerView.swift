// CanvasContainerView — the canvas component's root `UIView` (ADR 0027 §4): the action tray rail on the
// left, the renderer's view, the overlay layers (marquee, alignment guides, connection preview), the minimap
// and the inline editor on the right. It is the first responder for the canvas key commands and forwards
// everything to its `CanvasController`.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    @MainActor
    public final class CanvasContainerView: UIView {
        weak var controller: CanvasController?
        /// The 44 pt action tray rail (DESIGN §5, §12 #11).
        let tray = ActionTrayView()
        /// Clips the renderer and hosts the gestures; everything right of the tray.
        let canvasArea = UIView()
        /// View-space overlays above the nodes; never hit-tested.
        let overlayLayer = CALayer()
        let marqueeLayer = CAShapeLayer()
        let guidesLayer = CAShapeLayer()
        let previewLayer = CAShapeLayer()
        let minimap = CanvasMinimapView()
        /// Space is held (space+drag pans, DESIGN §5).
        private(set) var isSpaceDown = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            setUp()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            setUp()
        }

        private func setUp() {
            backgroundColor = CanvasPalette.surfaceSunken
            clipsToBounds = true
            canvasArea.clipsToBounds = true
            canvasArea.accessibilityLabel = "Flow canvas"
            addSubview(canvasArea)
            addSubview(tray)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in [guidesLayer, previewLayer, marqueeLayer] {
                layer.fillColor = nil
                layer.lineWidth = 1
                overlayLayer.addSublayer(layer)
            }
            previewLayer.lineWidth = CanvasGeometry.edgeWidth
            previewLayer.lineDashPattern = [4, 4]
            previewLayer.lineCap = .round
            marqueeLayer.lineWidth = 1
            overlayLayer.zPosition = 10
            canvasArea.layer.addSublayer(overlayLayer)
            CATransaction.commit()
            canvasArea.addSubview(minimap)
            applyOverlayColors()
            let restyle: (CanvasContainerView, UITraitCollection) -> Void = { view, _ in view.applyOverlayColors() }
            registerForTraitChanges([UITraitUserInterfaceStyle.self], handler: restyle)
        }

        private func applyOverlayColors() {
            let traits = traitCollection
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let accent = CanvasPalette.accent.resolvedColor(with: traits).cgColor
            guidesLayer.strokeColor = accent
            previewLayer.strokeColor = accent
            marqueeLayer.strokeColor = accent
            marqueeLayer.fillColor = CanvasPalette.accentSoft.resolvedColor(with: traits).cgColor
            CATransaction.commit()
        }

        /// Installs the renderer's view under the overlays.
        func install(rendererView: UIView) {
            rendererView.frame = canvasArea.bounds
            rendererView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            canvasArea.insertSubview(rendererView, at: 0)
        }

        /// The tray rail's width, `0` when hidden.
        var trayWidth: CGFloat {
            tray.isHidden ? 0 : ActionTrayView.width
        }

        override public func layoutSubviews() {
            super.layoutSubviews()
            let rail = trayWidth
            tray.frame = CGRect(x: 0, y: 0, width: rail, height: bounds.height)
            let oldSize = canvasArea.bounds.size
            canvasArea.frame = CGRect(x: rail, y: 0, width: max(bounds.width - rail, 0), height: bounds.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            overlayLayer.frame = canvasArea.bounds
            for layer in [guidesLayer, previewLayer, marqueeLayer] {
                layer.frame = overlayLayer.bounds
            }
            CATransaction.commit()
            let size = MinimapProjection.size
            let inset = DesignTokens.Spacing.sp4
            minimap.frame = CGRect(
                x: canvasArea.bounds.width - size.width - inset,
                y: canvasArea.bounds.height - size.height - inset,
                width: size.width,
                height: size.height
            )
            if oldSize != canvasArea.bounds.size {
                controller?.canvasAreaDidResize(from: oldSize)
            }
        }

        // MARK: Responder

        override public var canBecomeFirstResponder: Bool {
            true
        }

        override public func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                becomeFirstResponder()
            }
        }

        override public var keyCommands: [UIKeyCommand]? {
            controller?.keyCommands
        }

        override public func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if presses.contains(where: { $0.key?.keyCode == .keyboardSpacebar }) {
                isSpaceDown = true
                return
            }
            super.pressesBegan(presses, with: event)
        }

        override public func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if presses.contains(where: { $0.key?.keyCode == .keyboardSpacebar }) {
                isSpaceDown = false
                return
            }
            super.pressesEnded(presses, with: event)
        }

        override public func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            isSpaceDown = false
            super.pressesCancelled(presses, with: event)
        }

        override public func resignFirstResponder() -> Bool {
            isSpaceDown = false
            return super.resignFirstResponder()
        }

        /// Key commands and menu items with shortcut hints land here; the property list is the command's tag.
        @objc func performCanvasCommand(_ sender: UIKeyCommand) {
            controller?.performKeyCommand(sender)
        }

        @objc func performMenuCommand(_ sender: UICommand) {
            controller?.performMenuCommand(sender)
        }

        override public func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(performCanvasCommand(_:)) || action == #selector(performMenuCommand(_:)) {
                return true
            }
            return super.canPerformAction(action, withSender: sender)
        }
    }
#endif
