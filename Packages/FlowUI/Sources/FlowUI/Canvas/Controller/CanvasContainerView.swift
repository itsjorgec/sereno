// CanvasContainerView — the canvas component's root `UIView` (ADR 0027 §4): the action tray rail on the
// left, the renderer's view, the overlay layers (marquee, alignment guides, connection preview), the minimap
// and the inline editor on the right. It is the first responder for the canvas key commands and forwards
// everything to its `CanvasController`.

#if canImport(UIKit)
    import FlowEngine
    import SwiftUI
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
        private(set) var isSpaceDown = false {
            didSet {
                if isSpaceDown != oldValue {
                    updateHandCursor()
                }
            }
        }

        /// Catalyst has no system open-hand pointer (`UIPointerStyle` offers only effects, beams, custom
        /// shapes and `hidden()`), so while space is held over the canvas the pointer is hidden and this
        /// hand glyph follows it instead (DESIGN §5 "Space+drag pans").
        let handCursor = UIImageView()
        private var pointerInteraction: UIPointerInteraction?
        /// The pointer over the canvas area, in its coordinates; `nil` when outside.
        private var pointerLocation: CGPoint?
        /// A space+drag pan is in progress (closed hand).
        private var isGrabbing = false
        private var hoverSchedule = TrayHoverSchedule()
        private var hoverTimer: Task<Void, Never>?
        private var hoverCard: UIHostingController<TrayHoverCardOverlay>?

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
            tray.onHover = { [weak self] event in self?.handleTrayHover(event) }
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
            handCursor.isUserInteractionEnabled = false
            handCursor.isHidden = true
            handCursor.tintColor = CanvasPalette.textPrimary
            handCursor.contentMode = .center
            handCursor.frame = CGRect(x: 0, y: 0, width: Self.handSize, height: Self.handSize)
            handCursor.layer.zPosition = 20
            canvasArea.addSubview(handCursor)
            let pointer = UIPointerInteraction(delegate: self)
            canvasArea.addInteraction(pointer)
            pointerInteraction = pointer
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

        // MARK: Space+drag hand

        private static let handSize: CGFloat = 24

        /// The pointer moved over the canvas area (hover or drag), or left it (`nil`).
        func pointerMoved(to location: CGPoint?) {
            pointerLocation = location
            updateHandCursor()
        }

        /// A space+drag pan started or ended (open ↔ closed hand).
        func setGrabbing(_ grabbing: Bool) {
            guard grabbing != isGrabbing else { return }
            isGrabbing = grabbing
            updateHandCursor()
        }

        private func updateHandCursor() {
            let show = (isSpaceDown || isGrabbing) && pointerLocation != nil
            if show != !handCursor.isHidden {
                handCursor.isHidden = !show
                pointerInteraction?.invalidate()
            }
            guard show, let pointerLocation else { return }
            let name = isGrabbing ? "hand.raised.fill" : "hand.raised"
            if handCursor.accessibilityIdentifier != name {
                let config = UIImage.SymbolConfiguration(pointSize: Self.handSize * 0.75, weight: .regular)
                handCursor.image = UIImage(systemName: name, withConfiguration: config)
                handCursor.accessibilityIdentifier = name
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            handCursor.center = pointerLocation
            CATransaction.commit()
        }

        /// Takes keyboard focus so the space bar reaches `pressesBegan`, unless a text input (the inline
        /// editor, an inspector field) has it — hovering the canvas must not steal typing.
        func claimKeyboardFocus() {
            guard !isFirstResponder, window != nil else { return }
            FirstResponderProbe.found = nil
            UIApplication.shared.sendAction(
                #selector(UIResponder.sereno_reportFirstResponder(_:)), to: nil, from: nil, for: nil
            )
            let current = FirstResponderProbe.found
            FirstResponderProbe.found = nil
            if current is UITextInput {
                return
            }
            becomeFirstResponder()
        }

        // MARK: Responder

        override public var canBecomeFirstResponder: Bool {
            true
        }

        override public func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                becomeFirstResponder()
            } else {
                handleTrayHover(.exited)
            }
        }

        override public var keyCommands: [UIKeyCommand]? {
            controller?.keyCommands
        }

        override public func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            // Space with ⌘/⌥/⌃ is somebody else's shortcut; plain (or ⇧) space is the pan modifier.
            if presses.contains(where: {
                $0.key?.keyCode == .keyboardSpacebar
                    && $0.key?.modifierFlags.isDisjoint(with: [.command, .alternate, .control]) == true
            }) {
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
            if sender.input == UIKeyCommand.inputEscape {
                handleTrayHover(.escape)
            }
            controller?.performKeyCommand(sender)
        }

        @objc func performMenuCommand(_ sender: UICommand) {
            controller?.performMenuCommand(sender)
        }

        override public func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(performCanvasCommand(_:)) || action == #selector(performMenuCommand(_:)) {
                return true
            }
            // Edit › Delete is enabled while nodes or an edge are selected (task 6.14e).
            if action == #selector(delete(_:)) {
                return controller?.canDeleteSelection ?? false
            }
            return super.canPerformAction(action, withSender: sender)
        }
    }

    // MARK: - Tray hover card (D-52)

    extension CanvasContainerView {
        /// Runs `TrayHoverSchedule`'s commands: the 250 ms timer and the card overlay.
        func handleTrayHover(_ event: TrayHoverSchedule.Event) {
            for command in hoverSchedule.handle(event) {
                switch command {
                case let .schedule(delay):
                    hoverTimer?.cancel()
                    hoverTimer = Task { [weak self] in
                        try? await Task.sleep(for: delay)
                        guard !Task.isCancelled else { return }
                        self?.handleTrayHover(.timerFired)
                    }
                case .cancelTimer:
                    hoverTimer?.cancel()
                    hoverTimer = nil
                case let .show(type, frame):
                    showHoverCard(type, beside: frame)
                case .hide:
                    hideHoverCard()
                }
            }
        }

        /// Places the card 8 pt right of the rail, centred on the tile and kept inside the container; fades it
        /// in over `motion.fast` the first time, switches content in place while it already shows.
        private func showHoverCard(_ type: ActionType, beside tile: CGRect) {
            let host = hoverCardHost()
            let wasShowing = !host.view.isHidden
            host.rootView = TrayHoverCardOverlay(type: type)
            let margin = TrayHoverCardOverlay.margin
            let size = host.sizeThatFits(in: CGSize(
                width: TrayHoverCard.width + 2 * margin,
                height: .greatestFiniteMagnitude
            ))
            let cardHeight = size.height - 2 * margin
            let inset = DesignTokens.Spacing.sp2
            let centred = tile.midY - cardHeight / 2
            let y = max(inset, min(centred, bounds.height - cardHeight - inset))
            let x = tray.frame.maxX + DesignTokens.Spacing.sp2
            UIView.performWithoutAnimation {
                host.view.frame = CGRect(x: x - margin, y: y - margin, width: size.width, height: size.height)
                host.view.layoutIfNeeded()
            }
            bringSubviewToFront(host.view)
            guard !wasShowing else { return }
            host.view.alpha = 0
            host.view.isHidden = false
            UIView.animate(
                withDuration: DesignTokens.Motion.fast,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                host.view.alpha = 1
            }
        }

        /// Hides the card at once (no fade), so a click or drag never waits on it.
        private func hideHoverCard() {
            guard let view = hoverCard?.view else { return }
            view.layer.removeAllAnimations()
            view.alpha = 0
            view.isHidden = true
        }

        private func hoverCardHost() -> UIHostingController<TrayHoverCardOverlay> {
            if let hoverCard {
                return hoverCard
            }
            let host = UIHostingController(rootView: TrayHoverCardOverlay(type: .notify))
            host.sizingOptions = [.intrinsicContentSize]
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            host.view.accessibilityElementsHidden = true
            host.view.isHidden = true
            addSubview(host.view)
            hoverCard = host
            return host
        }
    }

    extension CanvasContainerView: UIPointerInteractionDelegate {
        public func pointerInteraction(
            _: UIPointerInteraction,
            regionFor request: UIPointerRegionRequest,
            defaultRegion: UIPointerRegion
        ) -> UIPointerRegion? {
            pointerLocation = request.location
            return defaultRegion
        }

        /// Hidden while the hand glyph stands in for it; otherwise the system arrow.
        public func pointerInteraction(_: UIPointerInteraction, styleFor _: UIPointerRegion) -> UIPointerStyle? {
            handCursor.isHidden ? nil : .hidden()
        }
    }

    /// Where `sereno_reportFirstResponder` leaves the responder that answered (`claimKeyboardFocus`).
    @MainActor
    private enum FirstResponderProbe {
        weak static var found: UIResponder?
    }

    extension UIResponder {
        /// Sent down the responder chain with a `nil` target: the first responder records itself.
        @objc func sereno_reportFirstResponder(_: Any?) {
            FirstResponderProbe.found = self
        }
    }
#endif
