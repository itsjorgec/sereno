// CanvasHarnessView — hosts either a bare `CanvasRenderer` (the scripted perf driver, with minimal gestures of
// its own) or a full `CanvasController` over a `CanvasPreviewHost` (interactive mode,
// `scripts/perf-canvas.sh --interactive`), with an fps / zoom overlay.
//
// Bare-renderer gestures: plain scroll pans; ⌘+scroll and pinch zoom around the cursor; click selects;
// click-drag on a node moves it (on the background it pans); ⌘0 fits.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    @MainActor
    public final class CanvasHarnessView: UIView, UIGestureRecognizerDelegate {
        public private(set) var renderer: (any CanvasRenderer)?
        /// The overlay costs a display link of its own; the scripted driver turns it off.
        public var showsOverlay = true {
            didSet { overlay.isHidden = !showsOverlay }
        }

        private let overlay = UILabel()
        private var overlayTitle = ""
        private var lastHit = "none"
        private var needsFit = false
        private var selection: Set<Slug> = []
        private var dragging: (slug: Slug, startOrigin: CGPoint)?
        private var displayLink: CADisplayLink?
        private var fpsWindowStart: CFTimeInterval = 0
        private var fpsFrames = 0
        private var fps = 0
        private var gestures: [UIGestureRecognizer] = []
        /// The interactive harness: the real canvas component over an in-memory host.
        public private(set) var controller: CanvasController?

        override public init(frame: CGRect) {
            super.init(frame: frame)
            setUp()
        }

        public required init?(coder: NSCoder) {
            super.init(coder: coder)
            setUp()
        }

        // MARK: Renderer hosting

        /// Adds `renderer.view` filling the bounds (below the overlay). Fit happens on the next layout unless
        /// the caller sets the viewport itself afterwards.
        public func install(_ renderer: any CanvasRenderer, fitOnLayout: Bool = false) {
            uninstall()
            self.renderer = renderer
            overlayTitle = type(of: renderer).displayName
            renderer.view.frame = bounds
            renderer.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            insertSubview(renderer.view, belowSubview: overlay)
            needsFit = fitOnLayout
            selection = []
            updateOverlay()
        }

        public func uninstall() {
            renderer?.view.removeFromSuperview()
            renderer = nil
            dragging = nil
            controller?.containerView.removeFromSuperview()
            controller = nil
            for gesture in gestures {
                gesture.isEnabled = true
            }
        }

        /// Hosts the real canvas component (interactive mode); the harness's own gestures step aside.
        public func install(controller: CanvasController, title: String) {
            uninstall()
            self.controller = controller
            overlayTitle = title
            let container = controller.containerView
            container.frame = bounds
            container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            insertSubview(container, belowSubview: overlay)
            for gesture in gestures {
                gesture.isEnabled = false
            }
            overlay.frame.origin.x = ActionTrayView.width + 8
            container.becomeFirstResponder()
            updateOverlay()
        }

        public func fit() {
            guard let renderer, bounds.width > 0 else { return }
            renderer.viewport = .fitting(renderer.scene.bounds, in: bounds.size)
            updateOverlay()
        }

        override public func layoutSubviews() {
            super.layoutSubviews()
            renderer?.view.frame = bounds
            controller?.containerView.frame = bounds
            if needsFit, bounds.width > 0, bounds.height > 0 {
                needsFit = false
                fit()
            }
        }

        // MARK: Setup

        private func setUp() {
            clipsToBounds = true
            overlay.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
            overlay.textColor = .white
            overlay.backgroundColor = UIColor.black.withAlphaComponent(0.6)
            overlay.numberOfLines = 0
            overlay.frame = CGRect(x: 8, y: 8, width: 260, height: 60)
            overlay.isUserInteractionEnabled = false
            addSubview(overlay)
            addGestures()
        }

        private func addGestures() {
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(handleScroll(_:)))
            scroll.allowedScrollTypesMask = [.continuous, .discrete]
            scroll.allowedTouchTypes = []
            addGestureRecognizer(scroll)
            gestures.append(scroll)

            let drag = UIPanGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
            drag.allowedTouchTypes = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
            drag.maximumNumberOfTouches = 1
            addGestureRecognizer(drag)
            gestures.append(drag)

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            addGestureRecognizer(pinch)
            gestures.append(pinch)

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.allowedTouchTypes = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
            addGestureRecognizer(tap)
            gestures.append(tap)
        }

        override public var keyCommands: [UIKeyCommand]? {
            guard controller == nil else { return nil }
            return [UIKeyCommand(title: "Fit", action: #selector(fitCommand), input: "0", modifierFlags: .command)]
        }

        override public var canBecomeFirstResponder: Bool {
            true
        }

        override public func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                displayLink?.invalidate()
                displayLink = nil
            } else {
                if controller == nil {
                    becomeFirstResponder()
                }
                if showsOverlay, displayLink == nil {
                    startDisplayLink()
                }
            }
        }

        // MARK: Gestures

        @objc private func fitCommand() {
            fit()
        }

        @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
            guard let renderer else { return }
            let translation = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            if gesture.modifierFlags.contains(.command) {
                // Scroll up zooms in, around the cursor.
                let factor = CanvasZoom.wheelZoomFactor(deltaY: translation.y)
                renderer.viewport = renderer.viewport.zoomed(by: factor, around: gesture.location(in: self))
            } else {
                renderer.viewport = renderer.viewport.panned(by: translation)
            }
            updateOverlay()
        }

        @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            guard let renderer else { return }
            let scale = gesture.scale
            gesture.scale = 1
            renderer.viewport = renderer.viewport.zoomed(
                by: CanvasZoom.pinchZoomFactor(scale: scale), around: gesture.location(in: self)
            )
            updateOverlay()
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let renderer else { return }
            let hit = renderer.hitTest(gesture.location(in: self))
            lastHit = Self.describe(hit)
            if case let .node(slug) = hit {
                selection = [slug]
            } else {
                selection = []
            }
            renderer.setSelection(selection)
            updateOverlay()
        }

        @objc private func handleDrag(_ gesture: UIPanGestureRecognizer) {
            guard let renderer else { return }
            switch gesture.state {
            case .began:
                if case let .node(slug) = renderer.hitTest(gesture.location(in: self)),
                   let frame = renderer.nodeFrame(slug)
                {
                    dragging = (slug, frame.origin)
                    gesture.setTranslation(.zero, in: self)
                }
            case .changed:
                if let dragging {
                    let translation = gesture.translation(in: self)
                    let scale = renderer.viewport.scale
                    renderer.moveNode(dragging.slug, to: CGPoint(
                        x: dragging.startOrigin.x + translation.x / scale,
                        y: dragging.startOrigin.y + translation.y / scale
                    ))
                } else {
                    let translation = gesture.translation(in: self)
                    gesture.setTranslation(.zero, in: self)
                    renderer.viewport = renderer.viewport.panned(by: translation)
                }
            default:
                dragging = nil
            }
            updateOverlay()
        }

        // MARK: Overlay

        private func startDisplayLink() {
            let link = CADisplayLink(target: self, selector: #selector(displayTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
            fpsWindowStart = 0
            fpsFrames = 0
        }

        @objc private func displayTick(_ link: CADisplayLink) {
            if fpsWindowStart == 0 {
                fpsWindowStart = link.timestamp
            }
            fpsFrames += 1
            let elapsed = link.timestamp - fpsWindowStart
            if elapsed >= 0.5 {
                fps = Int((Double(fpsFrames) / elapsed).rounded())
                fpsFrames = 0
                fpsWindowStart = link.timestamp
                updateOverlay()
            }
        }

        private func updateOverlay() {
            guard showsOverlay else { return }
            let scale = controller?.viewport.scale ?? renderer?.viewport.scale ?? 1
            let zoom = Int((scale * 100).rounded())
            if let controller {
                let lod = controller.renderer.isDetailed ? "text" : "LOD"
                let nodes = controller.flow.actions.count
                overlay.text = " \(overlayTitle)\n zoom \(zoom)%  \(fps) fps  \(lod)\n \(nodes) nodes"
                return
            }
            overlay.text = " \(overlayTitle)\n zoom \(zoom)%  \(fps) fps\n hit \(lastHit)"
        }

        private static func describe(_ hit: CanvasHit) -> String {
            switch hit {
            case .none: "none"
            case let .node(slug): "node \(slug.rawValue)"
            case let .inputPort(slug): "in-port \(slug.rawValue)"
            case let .outputPort(slug, port): "out-port \(slug.rawValue).\(port)"
            case let .edge(edge): "edge \(edge.from.rawValue)->\(edge.to.rawValue)"
            }
        }
    }
#endif
