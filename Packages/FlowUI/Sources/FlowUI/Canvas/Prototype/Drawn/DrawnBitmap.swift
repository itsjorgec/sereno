// DrawnBitmap — offscreen Core Graphics contexts set up exactly like the drawn canvas's own (y-down user space,
// flipped text matrix), for the per-node bitmap cache and pre-rasterised shadows (ADR 0015 option B).

#if canImport(UIKit)
    import CoreGraphics

    enum DrawnBitmap {
        private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        /// Renders `bounds` (in points) at `pixelsPerPoint` into a transparent image. `draw` sees a y-down
        /// context whose user space is the points of `bounds`.
        static func render(
            bounds: CGRect,
            pixelsPerPoint: CGFloat,
            draw: (CGContext) -> Void
        ) -> CGImage? {
            let width = max(Int((bounds.width * pixelsPerPoint).rounded(.up)), 1)
            let height = max(Int((bounds.height * pixelsPerPoint).rounded(.up)), 1)
            guard let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return nil }
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: pixelsPerPoint, y: -pixelsPerPoint)
            ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            draw(ctx)
            return ctx.makeImage()
        }
    }
#endif
