// DrawnBitmapCache — each node rasterised once into a `CGImage` at the current scale bucket and blitted per
// frame, the alternative to drawing vectors every frame that ADR 0015 option B is measured with.

#if canImport(UIKit)
    import CoreGraphics

    /// Per-node images, keyed by node index. An image is position-independent (moving a node keeps it);
    /// selection and appearance changes invalidate it; a zoom re-rasterises it once the zoom ends.
    @MainActor
    final class DrawnBitmapCache {
        struct Entry {
            let image: CGImage
            /// Device pixels per canvas point the image was rasterised at.
            let bucket: CGFloat
        }

        private var entries: [Int: Entry] = [:]

        /// Rasterisation densities: powers of two, so a continuous zoom crosses few of them.
        static func bucket(forPixelsPerPoint pixels: CGFloat) -> CGFloat {
            let clamped = min(max(pixels, 0.125), 8)
            return pow(2, log2(clamped).rounded(.up))
        }

        func entry(_ id: Int) -> Entry? {
            entries[id]
        }

        func invalidate(_ id: Int) {
            entries[id] = nil
        }

        func invalidateAll() {
            entries.removeAll(keepingCapacity: true)
        }

        var count: Int {
            entries.count
        }

        /// Rasterises `node` at `bucket` and stores it under `state.index`.
        @discardableResult
        func rasterize(
            _ node: CanvasNode,
            state: DrawnNodeState,
            bucket: CGFloat,
            painter: DrawnNodePainter,
            style: DrawnPaintStyle
        ) -> Entry? {
            var style = style
            style.pixelsPerPoint = bucket
            style.shadowOffsetScale = -bucket
            style.shadowBlurScale = bucket
            let bounds = DrawnMetrics.localVisualBounds(height: node.frame.height)
            let image = DrawnBitmap.render(bounds: bounds, pixelsPerPoint: bucket) { ctx in
                painter.paint(node, state: state, at: .zero, style: style, in: ctx)
            }
            guard let image else { return nil }
            let entry = Entry(image: image, bucket: bucket)
            entries[state.index] = entry
            return entry
        }
    }
#endif
