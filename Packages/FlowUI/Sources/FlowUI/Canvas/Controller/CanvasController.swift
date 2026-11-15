// CanvasController — the canvas component (ADR 0027 §4, DESIGN §12 #1–#5, #8, #10, #11): owns the
// renderer inside a `CanvasContainerView`, turns gestures, keys and menus into `CanvasHost` calls, and takes
// the document's changes back through `apply(flow:)`, `apply(selection:)`, `apply(selectedEdge:)` and
// `apply(runOverlay:)`.
//
// Split by concern: gestures (`+Gestures`), drags (`+Drags`), keys (`+Keyboard`), menus, tooltips and
// accessibility (`+Menus`), inline rename (`+Editing`).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    @MainActor
    public final class CanvasController: NSObject {
        public let host: any CanvasHost
        public let containerView: CanvasContainerView
        public private(set) var renderer: LayerTreeRenderer
        public private(set) var flow: Flow
        public private(set) var selection: Set<Slug>
        /// The selected edge (task 6.14e); one selection at a time, so it is `nil` while nodes are selected.
        public private(set) var selectedEdge: Edge?
        public private(set) var runOverlay: CanvasRunOverlay?
        /// Device names for node text (D-93); only names, rooms and types, never live values.
        public private(set) var deviceNames: CanvasDeviceNames
        /// Measures node subtitles for every scene this canvas builds; its width cache lives as long as the
        /// canvas, on the main actor, with no lock (D-93, ADR 0017).
        private let subtitleMeasure: CanvasTextMeasure

        /// Canvas toggles (DESIGN §6); the canvas menu's ✓ items change them and report through
        /// `onOptionsChange`.
        public var options: CanvasOptions {
            didSet { applyOptions(previous: oldValue) }
        }

        /// The options changed from the canvas menu.
        public var onOptionsChange: ((CanvasOptions) -> Void)?
        /// The zoom changed (throttled like `host.viewportChanged`).
        public var onZoomChange: ((CGFloat) -> Void)?
        /// "Auto-layout ⇧⌥L" (DESIGN §6); the item is disabled while `nil` (AutoLayout is task 6.13).
        public var autoLayoutHandler: (() -> Void)?

        public var viewport: CanvasViewport {
            get { renderer.viewport }
            set { setViewport(newValue, animated: false) }
        }

        // Interaction state (the `+` files).
        var nodeDrag: NodeDragState?
        var connectionDrag: ConnectionDragState?
        var marquee: MarqueeState?
        var panStart: CanvasViewport?
        /// Where the primary button went down (view points), recorded before the pan recognizer's slop so a
        /// drag is decided from the exact spot the user pressed (a port, DESIGN §5 "Connect").
        var pointerDown: CGPoint?
        weak var pointerDragRecognizer: UIPanGestureRecognizer?
        var pendingFlow: Flow?
        var hoverHit: CanvasHit = .none
        /// The last cursor position over the canvas, in view points (paste at the cursor, D-09).
        var lastPointer: CGPoint?
        var menuPoint: CGPoint = .zero
        var inlineEditor: CanvasInlineEditor?
        var menuCommands: [CanvasMenuCommand] = []
        lazy var cachedKeyCommands: [UIKeyCommand] = Self.makeKeyCommands()
        var viewportAnimation: ViewportAnimation?
        private var viewportNotify: Task<Void, Never>?
        private var needsInitialFit = true
        /// Whether a resize fits again (D-126): on from the opening fit and every ⌘0, off once the user moves.
        private(set) var fitFollow = CanvasFitFollow()

        public init(
            host: any CanvasHost, options: CanvasOptions = CanvasOptions(), deviceNames: CanvasDeviceNames = .notLoaded
        ) {
            self.host = host
            self.options = options
            self.deviceNames = deviceNames
            flow = host.flow
            selection = host.selection
            selectedEdge = host.selectedEdge
            containerView = CanvasContainerView()
            var tuning = LayerTreeRenderer.defaultOptions
            tuning.levelOfDetailZoom = options.levelOfDetailZoom
            tuning.grid = true
            let measure = CanvasTextMeasure.subtitle
            subtitleMeasure = measure
            renderer = LayerTreeRenderer(
                scene: CanvasScene(flow: host.flow, devices: deviceNames, measure: measure), options: tuning
            )
            super.init()
            containerView.controller = self
            containerView.install(rendererView: renderer.view)
            renderer.showsGrid = options.showGrid
            renderer.setSelection(selection)
            renderer.setSelectedEdge(selectedEdge)
            installInteractions()
            containerView.tray.onAdd = { [weak self] type in self?.addFromTray(type) }
            containerView.minimap.onJump = { [weak self] point in self?.center(on: point, animated: false) }
            containerView.minimap.setNodes(renderer.currentNodes)
            if let canvasView = renderer.view as? LayerTreeCanvasView {
                canvasView.decorate = { [weak self] element in self?.decorateAccessibility(element) }
                canvasView.edgeLabel = { [weak self] edge in self?.edgeAccessibilityLabel(edge) ?? "" }
            }
            updateMinimapVisibility()
        }

        // MARK: Document → canvas

        /// Redraws for a new Flow value; only changed layers are touched (ADR 0027 §4). During a node drag the
        /// value is held until the drag ends (the renderer already shows the dragged positions).
        public func apply(flow newFlow: Flow) {
            guard newFlow != flow || pendingFlow != nil else { return }
            if nodeDrag != nil {
                pendingFlow = newFlow
                return
            }
            pendingFlow = nil
            flow = newFlow
            renderer.apply(
                scene: CanvasScene(flow: newFlow, overlay: runOverlay, devices: deviceNames, measure: subtitleMeasure)
            )
            if let selectedEdge, !newFlow.edges.contains(selectedEdge) {
                self.selectedEdge = nil
            }
            renderer.setSelectedEdge(selectedEdge)
            containerView.minimap.setNodes(renderer.currentNodes)
            updateMinimapViewport()
            inlineEditor?.reposition()
        }

        /// The document's selection (the canvas reports its own through `host.setSelection` first).
        public func apply(selection newSelection: Set<Slug>) {
            guard newSelection != selection else { return }
            selection = newSelection
            renderer.setSelection(newSelection)
            (renderer.view as? LayerTreeCanvasView)?.invalidateAccessibilityElements()
        }

        /// The document's edge selection (the canvas reports its own through `host.setSelectedEdge` first).
        public func apply(selectedEdge edge: Edge?) {
            guard edge != selectedEdge else { return }
            selectedEdge = edge
            renderer.setSelectedEdge(edge)
            (renderer.view as? LayerTreeCanvasView)?.invalidateAccessibilityElements()
        }

        /// A selected run's styles (DESIGN §9, D-23); `nil` restores the normal look.
        public func apply(runOverlay overlay: CanvasRunOverlay?) {
            guard overlay != runOverlay else { return }
            runOverlay = overlay
            renderer.apply(scene: CanvasScene(
                flow: flow,
                overlay: overlay,
                devices: deviceNames,
                measure: subtitleMeasure
            ))
            renderer.apply(runOverlay: overlay)
        }

        /// The Home's device names changed (first load, a rename, a device added or removed): the renderer diffs
        /// and restyles only the nodes whose text changed (D-93). During a node drag the redraw waits for the
        /// drag's end, like a Flow change does.
        public func apply(deviceNames names: CanvasDeviceNames) {
            guard names != deviceNames else { return }
            deviceNames = names
            if nodeDrag != nil {
                pendingFlow = pendingFlow ?? flow
                return
            }
            renderer.apply(scene: CanvasScene(
                flow: flow,
                overlay: runOverlay,
                devices: names,
                measure: subtitleMeasure
            ))
            (renderer.view as? LayerTreeCanvasView)?.invalidateAccessibilityElements()
        }

        /// Selection made on the canvas: shown at once, then reported to the host. Selecting nodes drops the
        /// edge selection (the host's `setSelection` clears its own).
        func select(_ newSelection: Set<Slug>) {
            if selectedEdge != nil, !newSelection.isEmpty {
                selectedEdge = nil
                renderer.setSelectedEdge(nil)
                (renderer.view as? LayerTreeCanvasView)?.invalidateAccessibilityElements()
            }
            guard newSelection != selection else { return }
            selection = newSelection
            renderer.setSelection(newSelection)
            // The elements carry the `.selected` trait; rebuild them lazily (DESIGN §11).
            (renderer.view as? LayerTreeCanvasView)?.invalidateAccessibilityElements()
            host.setSelection(newSelection)
        }

        /// An edge selected on the canvas (click, context menu) or `nil`: the node selection clears, the edge is
        /// drawn selected and announced (DESIGN §11), then reported to the host.
        func selectEdge(_ edge: Edge?) {
            if edge != nil, !selection.isEmpty {
                selection = []
                renderer.setSelection([])
            }
            guard edge != selectedEdge else { return }
            selectedEdge = edge
            renderer.setSelectedEdge(edge)
            host.setSelectedEdge(edge)
            (renderer.view as? LayerTreeCanvasView)?.invalidateAccessibilityElements()
            if let edge, UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement, argument: edgeAccessibilityLabel(edge))
            }
        }

        /// Deselects nodes and the edge (a plain click on empty canvas, ⎋).
        func deselectAll() {
            select([])
            selectEdge(nil)
        }

        /// "edge from Lamp to Notify, selected" (DESIGN §11).
        func edgeAccessibilityLabel(_ edge: Edge) -> String {
            CanvasSelectionRules.accessibilityLabel(of: edge, in: flow, selected: edge == selectedEdge)
        }

        /// ⌫ / ⇧⌫ and Edit › Delete: the selected edge, else the selected nodes (D-04).
        func deleteSelection(reconnecting: Bool) {
            switch CanvasSelectionRules.deletion(
                selection: selection, selectedEdge: selectedEdge, reconnecting: reconnecting
            ) {
            case let .edge(edge): host.deleteEdge(edge)
            case let .actions(slugs, reconnecting): host.deleteActions(slugs, reconnecting: reconnecting)
            case .nothing: break
            }
        }

        /// Whether Edit › Delete has anything to remove.
        var canDeleteSelection: Bool {
            CanvasSelectionRules.canDelete(selection: selection, selectedEdge: selectedEdge)
        }

        private func applyOptions(previous: CanvasOptions) {
            renderer.showsGrid = options.showGrid
            renderer.levelOfDetailZoom = options.levelOfDetailZoom
            if options.showMinimap != previous.showMinimap {
                updateMinimapVisibility()
            }
        }

        /// A canvas-menu toggle (DESIGN §6 ✓ items).
        func toggleOption(_ keyPath: WritableKeyPath<CanvasOptions, Bool>) {
            options[keyPath: keyPath].toggle()
            onOptionsChange?(options)
        }

        // MARK: Viewport

        /// The size of the drawable canvas (right of the tray).
        var canvasSize: CGSize {
            containerView.canvasArea.bounds.size
        }

        func setViewport(_ new: CanvasViewport, animated: Bool) {
            viewportAnimation?.cancel()
            viewportAnimation = nil
            guard animated, !UIAccessibility.isReduceMotionEnabled else {
                applyViewport(new)
                scheduleViewportNotification(immediately: true)
                return
            }
            let step: (CanvasViewport, Bool) -> Void = { [weak self] viewport, finished in
                self?.applyViewport(viewport)
                if finished {
                    self?.viewportAnimation = nil
                    self?.scheduleViewportNotification(immediately: true)
                }
            }
            let animation = ViewportAnimation(
                from: renderer.viewport, to: new, duration: DesignTokens.Motion.slow, step: step
            )
            viewportAnimation = animation
            animation.start()
        }

        /// The per-frame path (gestures): the renderer, the minimap and the inline editor.
        func applyViewport(_ new: CanvasViewport) {
            renderer.viewport = new
            updateMinimapViewport()
            inlineEditor?.reposition()
            if viewportAnimation == nil {
                scheduleViewportNotification(immediately: false)
            }
        }

        /// `host.viewportChanged` and `onZoomChange` at most every 100 ms during continuous gestures (the host
        /// persists the viewport and updates the toolbar; per-frame SwiftUI updates would cost frames).
        func scheduleViewportNotification(immediately: Bool) {
            if immediately {
                viewportNotify?.cancel()
                viewportNotify = nil
                notifyViewport()
                return
            }
            guard viewportNotify == nil else { return }
            viewportNotify = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                self?.viewportNotify = nil
                self?.notifyViewport()
            }
        }

        private func notifyViewport() {
            host.viewportChanged(renderer.viewport)
            onZoomChange?(renderer.viewport.scale)
        }

        func canvasAreaDidResize(from oldSize: CGSize) {
            updateMinimapVisibility()
            if needsInitialFit {
                guard canvasSize.width > 0, canvasSize.height > 0 else { return }
                needsInitialFit = false
                fitToScreen(animated: false)
            } else {
                followResize(from: oldSize)
            }
        }

        /// D-126: while the fit is provisional a resize fits again, at once; otherwise the zoom stays and the
        /// canvas point at the centre stays at the centre. A zoom animation the user started finishes as it was.
        private func followResize(from oldSize: CGSize) {
            guard fitFollow.isFollowing || viewportAnimation == nil else {
                updateMinimapViewport()
                return
            }
            let next = fitFollow.viewport(
                afterResize: renderer.viewport, from: oldSize, to: canvasSize, nodes: renderer.currentNodes
            )
            guard next != renderer.viewport else {
                updateMinimapViewport()
                return
            }
            viewportAnimation?.cancel()
            viewportAnimation = nil
            applyViewport(next)
        }

        /// The user zoomed or panned: resizes stop fitting (D-126).
        func userMovedViewport() {
            fitFollow.userMoved()
        }

        /// ⌘0: fit the selection when more than one node is selected, else the Flow; 24 pt padding, capped
        /// at 100%, animated 240 ms (DESIGN §5, D-03). The fit then follows resizes until the user moves (D-126).
        public func fitToScreen(animated: Bool = true) {
            fitFollow.fitted(selection: selection)
            guard let bounds = CanvasZoom.fitBounds(nodes: renderer.currentNodes, selection: selection),
                  canvasSize.width > 0
            else { return }
            setViewport(.fitting(bounds, in: canvasSize), animated: animated)
        }

        /// Zoom to `scale` around the view centre (the toolbar's 100% / 50% / 200%, ⌘⇧0).
        public func zoom(to scale: CGFloat, animated: Bool = true) {
            userMovedViewport()
            let centre = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            setViewport(CanvasZoom.viewport(renderer.viewport, scale: scale, around: centre), animated: animated)
        }

        /// ⌘+ / ⌘−: 1.2× steps around the view centre (DESIGN §5).
        public func zoomIn() {
            zoom(to: CanvasZoom.stepped(renderer.viewport.scale, zoomIn: true), animated: false)
        }

        public func zoomOut() {
            zoom(to: CanvasZoom.stepped(renderer.viewport.scale, zoomIn: false), animated: false)
        }

        /// Centres a node (⇥ navigation, find) at the current zoom, 180 ms (the mockup's `centreOn`).
        public func center(on slug: Slug, animated: Bool = true) {
            guard let frame = renderer.nodeFrame(slug) else { return }
            center(on: CGPoint(x: frame.midX, y: frame.midY), animated: animated)
        }

        public func center(on canvasPoint: CGPoint, animated: Bool = true) {
            userMovedViewport()
            let target = CanvasZoom.centered(on: canvasPoint, scale: renderer.viewport.scale, in: canvasSize)
            setViewport(target, animated: animated)
        }

        // MARK: Minimap

        func updateMinimapVisibility() {
            let visible = MinimapProjection.isVisible(canvasWidth: canvasSize.width, option: options.showMinimap)
            containerView.minimap.isHidden = !visible
            if visible {
                updateMinimapViewport()
            }
        }

        func updateMinimapViewport() {
            guard !containerView.minimap.isHidden else { return }
            let visible = renderer.viewport.visibleCanvasRect(in: CGRect(origin: .zero, size: canvasSize))
            containerView.minimap.setVisibleRect(visible)
        }

        // MARK: Tray

        /// A tray click: add at the viewport centre; the host cascades to a free spot (D-10).
        private func addFromTray(_ type: ActionType) {
            let centre = renderer.viewport.canvasPoint(from: CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
            host.addAction(type, at: centre, connectingFrom: nil)
        }

        // MARK: Helpers

        /// The canvas point under a view point of the canvas area.
        func canvasPoint(_ viewPoint: CGPoint) -> CGPoint {
            renderer.viewport.canvasPoint(from: viewPoint)
        }

        /// Where ⌘V pastes: the cursor when it is over the canvas, else the view centre (D-09).
        var pastePoint: CGPoint {
            canvasPoint(lastPointer ?? CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
        }
    }

    /// A 240 ms `ease` viewport animation on a display link (DESIGN §2.3).
    @MainActor
    final class ViewportAnimation: NSObject {
        private let from: CanvasViewport
        private let to: CanvasViewport
        private let duration: TimeInterval
        private let step: (CanvasViewport, Bool) -> Void
        private var link: CADisplayLink?
        private var startTime: CFTimeInterval = 0

        init(
            from: CanvasViewport,
            to: CanvasViewport,
            duration: TimeInterval,
            step: @escaping (CanvasViewport, Bool) -> Void
        ) {
            self.from = from
            self.to = to
            self.duration = duration
            self.step = step
        }

        func start() {
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func cancel() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick(_ link: CADisplayLink) {
            if startTime == 0 {
                startTime = link.timestamp
            }
            let progress = min((link.timestamp - startTime) / duration, 1)
            let eased = CanvasZoom.ease(CGFloat(progress))
            let finished = progress >= 1
            if finished {
                cancel()
            }
            step(finished ? to : CanvasZoom.interpolate(from, to, progress: eased), finished)
        }
    }
#endif
