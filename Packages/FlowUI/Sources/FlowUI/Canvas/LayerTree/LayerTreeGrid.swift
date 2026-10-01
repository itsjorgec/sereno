// LayerTreeGrid — the `grid.dot` canvas background (DESIGN §2.2, §2.4) as one pattern-filled layer.

#if canImport(UIKit)
    import UIKit

    /// The dot grid: a single `CALayer` in canvas space whose background is a 24 pt pattern tile with one dot,
    /// so it pans and zooms with the container transform at the cost of one layer. It covers the scene bounds
    /// plus a margin wide enough for `zoom.min` on a large window.
    @MainActor
    enum LayerTreeGrid {
        static let margin: CGFloat = 8000
        static let dotDiameter: CGFloat = 2
        /// Tile bitmap scale: sharp to 200% on a 2× screen; the compositor filters it beyond.
        static let tileScale: CGFloat = 4

        static func makeLayer(covering bounds: CGRect, style: LayerTreeStyle) -> CALayer {
            let pitch = CanvasGeometry.gridDotPitch
            let grown = bounds.insetBy(dx: -margin, dy: -margin)
            // Snap so the tile centres (the dots) land on multiples of the pitch in canvas space.
            let origin = CGPoint(
                x: (grown.minX / pitch).rounded(.down) * pitch - pitch / 2,
                y: (grown.minY / pitch).rounded(.down) * pitch - pitch / 2
            )
            let layer = CALayer()
            layer.frame = CGRect(
                origin: origin,
                size: CGSize(
                    width: (grown.width / pitch).rounded(.up) * pitch,
                    height: (grown.height / pitch).rounded(.up) * pitch
                )
            )
            apply(style: style, to: layer)
            return layer
        }

        static func apply(style: LayerTreeStyle, to layer: CALayer) {
            let pitch = CanvasGeometry.gridDotPitch
            let format = UIGraphicsImageRendererFormat()
            format.scale = tileScale
            format.opaque = false
            let tile = UIGraphicsImageRenderer(size: CGSize(width: pitch, height: pitch), format: format)
                .image { context in
                    context.cgContext.setFillColor(style.gridDot)
                    context.cgContext.fillEllipse(
                        in: CGRect(
                            x: (pitch - dotDiameter) / 2, y: (pitch - dotDiameter) / 2,
                            width: dotDiameter, height: dotDiameter
                        )
                    )
                }
            layer.backgroundColor = UIColor(patternImage: tile).cgColor
        }
    }
#endif
