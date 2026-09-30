// DrawnRenderOptions — the measurement axes of the drawn renderer (ADR 0015 option B) and what one frame cost.
// The shipped default is the configuration the ADR compares; the others exist so the numbers can be re-taken.

#if canImport(UIKit)
    import CoreGraphics

    /// Internal switches for the drawn renderer. `DrawnLayerRenderer.init(scene:)` uses `.default`.
    struct DrawnRenderOptions: Sendable {
        /// Blit a per-node `CGImage` (rasterised at the current scale bucket, re-rasterised on zoom end) instead
        /// of drawing vectors and cached `CTLine`s per node per frame.
        var nodeBitmapCache = false
        var shadow: DrawnShadowMode = .image
        var edgeStroke: DrawnEdgeStroke = .batched
        /// Below this viewport scale `.auto` batches all edges into one stroke; above it, strokes per edge.
        var batchBelowScale: CGFloat = 0.2
        /// `CALayer.drawsAsynchronously`: `draw(_:)` still runs on the main thread but only records a display
        /// list, which is rasterised outside the app's main thread (measured: no CG rasterisation left in the
        /// app process). The deciding switch for this prototype: synchronous CPU rasterisation of the fixture
        /// costs 25–140 ms a frame, the recording costs 1–6 ms.
        var drawsAsynchronously = true
        /// Hybrid pan: translate the drawn layer (compositor only) while the scale is unchanged, redraw on pan
        /// end or when the translation leaves the overscan margin. ADR 0015 compares the pure per-frame redraw.
        var hybridPan = false
        /// Margin drawn around the visible rect in hybrid mode, in view points per side.
        var hybridOverscan: CGFloat = 256
        /// Names smaller than this many device pixels are drawn as bars (level of detail).
        var greekBelowPixels: CGFloat = 6
        /// The dot grid is skipped when its on-screen pitch is below this many view points.
        var gridMinPitch: CGFloat = 8
        /// Bitmap-cache mode: milliseconds per frame spent rasterising before falling back to stale images.
        var rasterBudgetMs: Double = 3
        /// Quiet period that ends a zoom (bitmap re-rasterisation) or a hybrid pan (redraw).
        var settleDelayMs = 150

        static let `default` = DrawnRenderOptions()
    }

    /// How visible edges are handed to Core Graphics (DESIGN §4). With asynchronous drawing one batched stroke
    /// is fastest at every zoom. With synchronous CPU rasterisation the batch is cheapest at fit but its cost
    /// grows with the crossings inside the union, and per-edge strokes of only the on-screen pieces
    /// (`DrawnEdgeSegments`) win when zoomed in — hence `.auto` for that configuration.
    enum DrawnEdgeStroke: String, Sendable {
        /// All visible whole paths in one `strokePath` (plus one for error edges).
        case batched
        /// One `strokePath` per edge, with only the edge's on-screen pieces.
        case perEdge
        /// `batched` below `batchBelowScale`, `perEdge` above.
        case auto
    }

    /// What the last `draw(_:)` did — read by ad-hoc measurement loops (and the harness, if it wants).
    struct DrawnDrawStats: Sendable {
        var lastDrawMs: Double = 0
        var visibleNodes = 0
        var visibleEdges = 0
        var rasterizedNodes = 0
        var draws = 0
    }
#endif
