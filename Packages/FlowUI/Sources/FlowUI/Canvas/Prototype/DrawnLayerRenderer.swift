// DrawnLayerRenderer — ADR 0015 option B: one custom-drawn `CALayer` (Core Graphics) for every node and
// edge, redrawn per frame, culled to the visible rect (PRD §11.11, DESIGN §3–§5).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// The single-layer canvas prototype (ADR 0015 option B, PRD §11.11).
    ///
    /// One opaque view's backing layer is redrawn with Core Graphics whenever the viewport changes: the grid,
    /// then every edge whose bounds meet the visible canvas rect (cached `CGPath`s, one batched stroke), then
    /// every visible node (DESIGN §3, cached `CTLine`s). Culling uses the shared `CanvasSpatialIndex`.
    /// Moves and selection changes redraw only the dirty rect (`setNeedsDisplay(in:)`). The layer draws
    /// asynchronously (`drawsAsynchronously`): `draw(_:)` records on the main thread, rasterisation happens
    /// off it. See `DrawnRenderOptions` for the bitmap-cache, shadow, edge-stroke and hybrid-pan variants.
    @MainActor
    public final class DrawnLayerRenderer: CanvasRenderer {
        public static let identifier = "drawn"
        public static let displayName = "Single custom-drawn layer"

        public let scene: CanvasScene
        public var view: UIView {
            container
        }

        public var viewport: CanvasViewport = .identity {
            didSet { viewportDidChange(from: oldValue) }
        }

        let options: DrawnRenderOptions
        let container = DrawnContainerView()
        let canvasView = DrawnCanvasView()
        let graph: DrawnGraph
        let painter: DrawnNodePainter
        let bitmaps = DrawnBitmapCache()
        var selection: Set<Int> = []
        /// The viewport the drawn view's contents were drawn at. Equal to `viewport` except while a hybrid pan
        /// translates the layer instead of redrawing it.
        var drawnViewport: CanvasViewport = .identity
        /// Bitmap-cache mode: the density node images are (re-)rasterised at; moves only when a zoom ends.
        var rasterBucket: CGFloat?
        var stats = DrawnDrawStats()
        /// Called after every draw — for ad-hoc measurement loops.
        var drawObserver: ((DrawnDrawStats) -> Void)?
        var followUpScheduled = false
        private var zoomEndTask: Task<Void, Never>?
        private var panEndTask: Task<Void, Never>?

        public convenience init(scene: CanvasScene) {
            self.init(scene: scene, options: .default)
        }

        init(scene: CanvasScene, options: DrawnRenderOptions) {
            self.scene = scene
            self.options = options
            graph = DrawnGraph(scene: scene)
            painter = DrawnNodePainter(palette: DrawnPalette(traits: UITraitCollection.current))
            container.backgroundColor = CanvasPalette.surfaceSunken
            container.clipsToBounds = true
            container.addSubview(canvasView)
            canvasView.layer.drawsAsynchronously = options.drawsAsynchronously
            canvasView.drawHandler = { [weak self] ctx, rect in
                self?.drawContent(in: ctx, dirtyRect: rect)
            }
            canvasView.onAppearanceChange = { [weak self] in
                self?.appearanceDidChange()
            }
            container.onLayout = { [weak self] in
                self?.layoutCanvas()
            }
        }

        // MARK: CanvasRenderer

        public func hitTest(_ pointInView: CGPoint) -> CanvasHit {
            graph.hit(at: viewport.canvasPoint(from: pointInView))
        }

        public func setSelection(_ selection: Set<Slug>) {
            let next = Set(selection.compactMap(graph.index(of:)))
            let changed = next.symmetricDifference(self.selection)
            self.selection = next
            for id in changed {
                bitmaps.invalidate(id)
                invalidate(canvasRect: DrawnMetrics.visualBounds(of: graph.nodes[id].frame))
            }
        }

        public func moveNode(_ slug: Slug, to origin: CGPoint) {
            guard let id = graph.index(of: slug) else { return }
            let dirty = graph.move(id, to: origin)
            if !dirty.isNull {
                invalidate(canvasRect: dirty)
            }
        }

        public func nodeFrame(_ slug: Slug) -> CGRect? {
            graph.index(of: slug).map { graph.nodes[$0].frame }
        }

        // MARK: Invalidation

        /// Margin the drawn view extends past the container on each side (hybrid pan only).
        var overscan: CGFloat {
            options.hybridPan ? options.hybridOverscan : 0
        }

        /// Canvas → drawn-view coordinates for the current contents.
        var contentTransform: CGAffineTransform {
            CGAffineTransform(
                translationX: drawnViewport.offset.x + overscan,
                y: drawnViewport.offset.y + overscan
            ).scaledBy(x: drawnViewport.scale, y: drawnViewport.scale)
        }

        /// Redraws only `canvasRect` (DESIGN §5 / PRD §11.11: only dirty nodes redraw).
        func invalidate(canvasRect: CGRect) {
            canvasView.setNeedsDisplay(canvasRect.applying(contentTransform).insetBy(dx: -1, dy: -1))
        }

        private func redrawAll() {
            canvasView.transform = .identity
            drawnViewport = viewport
            canvasView.setNeedsDisplay()
        }

        private func layoutCanvas() {
            canvasView.transform = .identity
            let bounds = container.bounds.insetBy(dx: -overscan, dy: -overscan)
            canvasView.bounds = CGRect(origin: .zero, size: bounds.size)
            canvasView.center = CGPoint(x: bounds.midX, y: bounds.midY)
            redrawAll()
        }

        private func appearanceDidChange() {
            painter.reset(palette: DrawnPalette(traits: canvasView.traitCollection))
            bitmaps.invalidateAll()
            canvasView.setNeedsDisplay()
        }

        private func viewportDidChange(from old: CanvasViewport) {
            if old.scale != viewport.scale, options.nodeBitmapCache {
                zoomEndTask?.cancel()
                zoomEndTask = settle { $0.zoomDidEnd() }
            }
            guard options.hybridPan else {
                redrawAll()
                return
            }
            let dx = viewport.offset.x - drawnViewport.offset.x
            let dy = viewport.offset.y - drawnViewport.offset.y
            guard viewport.scale == drawnViewport.scale, abs(dx) <= overscan, abs(dy) <= overscan else {
                redrawAll()
                return
            }
            canvasView.transform = CGAffineTransform(translationX: dx, y: dy)
            panEndTask?.cancel()
            panEndTask = settle { $0.redrawAll() }
        }

        private func zoomDidEnd() {
            rasterBucket = DrawnBitmapCache.bucket(forPixelsPerPoint: pixelsPerPoint)
            canvasView.setNeedsDisplay()
        }

        /// Runs `action` after the settle delay unless cancelled first.
        private func settle(_ action: @escaping (DrawnLayerRenderer) -> Void) -> Task<Void, Never> {
            let delay = options.settleDelayMs
            return Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self else { return }
                action(self)
            }
        }

        /// Device pixels per canvas point at the drawn viewport.
        var pixelsPerPoint: CGFloat {
            drawnViewport.scale * canvasView.contentScaleFactor
        }
    }
#endif
