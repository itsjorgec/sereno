// LayerTreeOptions — the renderer's tuning knobs, at the values ADR 0015 measured best (task 2.5). The losing
// experiments (merged edge layer, `CALayer.hitTest`, rasterised nodes) were removed with the prototype.

#if canImport(UIKit)
    import CoreGraphics

    /// Internal tuning for `LayerTreeRenderer` (PRD §11.11, ADR 0015).
    struct LayerTreeOptions {
        /// `shadow.node` (DESIGN §2.4) with an explicit `shadowPath`.
        var shadows = true
        /// Re-rasterise text at screen scale × zoom once a zoom settles (DESIGN §2.1: node text scales with zoom).
        var rescaleTextOnZoomEnd = true
        /// The `grid.dot` background (DESIGN §2.2).
        var grid = true
        /// Quiet period after the last `viewport` change before text is re-rasterised (ADR 0015: ≥ 150 ms).
        var rescaleDelay: Duration = .milliseconds(150)
        /// Nodes re-rasterised (or switched in or out of level-of-detail) per frame (≈ 0.13 ms per node at
        /// 200% on the M2 Pro).
        var rescaleChunk = 24
        /// Lower bound for text `contentsScale` when zoomed far out, so bitmaps never collapse to nothing.
        var minimumTextScale: CGFloat = 0.5
        /// Below this zoom nodes draw no text and no port labels (ADR 0015 binding; `CanvasOptions`).
        var levelOfDetailZoom: CGFloat = 0.35
    }
#endif
