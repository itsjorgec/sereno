// LayerTreeOptions — the switches the ADR 0015 option-A prototype was measured with (task 2.5). The defaults
// are the configuration that measured best; the others stay so task 2.8 can re-run the comparison.

#if canImport(UIKit)
    import CoreGraphics

    /// Internal experiment flags for `LayerTreeRenderer` (PRD §11.11, ADR 0015).
    struct LayerTreeOptions {
        /// How the 800 edges are put on screen (DESIGN §4).
        enum EdgeMode {
            /// One `CAShapeLayer` per edge; a node move re-paths only its incident layers.
            case perEdge
            /// One `CAShapeLayer` whose path is every cached edge path; a node move re-joins the cached paths.
            case merged
        }

        /// How `hitTest(_:)` finds what is under the cursor (PRD §11.11 "hit-testing < 1 ms").
        enum HitTestMode {
            /// `CanvasSpatialIndex` over the current node frames and edge bounds, then geometry.
            case spatialIndex
            /// `CALayer.hitTest(_:)` on the layer tree (ports widen `contains` to the 24 pt target).
            case layerTree
        }

        var edgeMode: EdgeMode = .perEdge
        var hitTestMode: HitTestMode = .spatialIndex
        /// `shadow.node` (DESIGN §2.4) with an explicit `shadowPath`.
        var shadows = true
        /// `shouldRasterize` on every node layer, `rasterizationScale` following the zoom.
        var rasterizeNodes = false
        /// Re-rasterise text at screen scale × zoom once a zoom settles (DESIGN §2.1: node text scales with zoom).
        var rescaleTextOnZoomEnd = true
        /// The `grid.dot` background (DESIGN §2.2).
        var grid = true
        /// Quiet period after the last `viewport` change before text is re-rasterised.
        var rescaleDelay: Duration = .milliseconds(150)
        /// Nodes re-rasterised per frame after a zoom (≈ 0.13 ms per node at 200% on the M2 Pro).
        var rescaleChunk = 24
        /// Lower bound for text `contentsScale` when zoomed far out, so bitmaps never collapse to nothing.
        var minimumTextScale: CGFloat = 0.5
    }
#endif
