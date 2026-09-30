// DrawnIconCache — the per-type icon glyphs of DESIGN §3, rasterised once per (type, pixel size bucket) so a
// frame of the drawn renderer (ADR 0015 option B) only blits them.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// SF Symbols standing in for the mockup's per-type SVG icons (`mockups/shared/sample-flow.js` `ICONS`),
    /// tinted with the category colour and cached per power-of-two pixel size.
    @MainActor
    final class DrawnIconCache {
        private struct Key: Hashable {
            var type: ActionType
            var pixels: Int
        }

        private var images: [Key: CGImage] = [:]
        private var palette: DrawnPalette

        init(palette: DrawnPalette) {
            self.palette = palette
        }

        func reset(palette: DrawnPalette) {
            self.palette = palette
            images.removeAll()
        }

        /// The glyph for `type` rasterised at no less than `pixelsPerPoint` × 15 pt, or `nil` when it would be
        /// smaller than 3 px (the tile alone reads at that size).
        func image(for type: ActionType, pixelsPerPoint: CGFloat) -> CGImage? {
            let wanted = DrawnMetrics.iconGlyphSize * pixelsPerPoint
            guard wanted >= 3 else { return nil }
            let pixels = min(1 << Int(log2(wanted).rounded(.up)), 128)
            let key = Key(type: type, pixels: pixels)
            if let image = images[key] {
                return image
            }
            let image = render(type, pixels: pixels)
            images[key] = image
            return image
        }

        private func render(_ type: ActionType, pixels: Int) -> CGImage? {
            let size = CGSize(width: pixels, height: pixels)
            let configuration = UIImage.SymbolConfiguration(pointSize: CGFloat(pixels) * 0.8, weight: .semibold)
            guard let symbol = UIImage(systemName: Self.symbolName(for: type), withConfiguration: configuration)?
                .withTintColor(UIColor(cgColor: palette.category(type.category)), renderingMode: .alwaysOriginal)
            else { return nil }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                let fit = min(size.width / symbol.size.width, size.height / symbol.size.height, 1)
                let drawn = CGSize(width: symbol.size.width * fit, height: symbol.size.height * fit)
                symbol.draw(in: CGRect(
                    x: (size.width - drawn.width) / 2,
                    y: (size.height - drawn.height) / 2,
                    width: drawn.width,
                    height: drawn.height
                ))
            }
            return image.cgImage
        }

        static func symbolName(for type: ActionType) -> String {
            symbolNames[type] ?? "square"
        }

        private static let symbolNames: [ActionType: String] = [
            .deviceEvent: "bolt",
            .schedule: "clock",
            .webhook: "globe",
            .httpRequest: "arrow.up.right",
            .deviceAction: "lightbulb",
            .condition: "arrow.triangle.branch",
            .transform: "shuffle",
            .delay: "hourglass",
            .store: "cylinder",
            .notify: "bell",
            .sendToFlow: "arrow.right.square",
        ]
    }
#endif
