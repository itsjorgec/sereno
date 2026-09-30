// PillAttachment — one atomic `{{ … }}` pill in the template text view: an `NSTextAttachment` drawn as a
// rounded, state-tinted chip (DESIGN §8, D-14: one caret stop, ⌫ removes it whole, wraps as a unit).
// Catalyst only.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// An attachment standing for one pill. It carries the pill's raw source so the text view can rebuild the
    /// raw template from its storage after any native edit.
    final class PillAttachment: NSTextAttachment {
        /// The pill as segmented.
        let pill: Pill
        /// The exact source of the pill, `{{` through `}}`.
        let rawSource: String

        /// Horizontal padding inside the chip.
        static let horizontalPadding: CGFloat = 4
        /// Extra height above and below the text line.
        static let verticalPadding: CGFloat = 1

        @MainActor
        init(pill: Pill, rawSource: String, traits: UITraitCollection, maxWidth: CGFloat) {
            self.pill = pill
            self.rawSource = rawSource
            super.init(data: nil, ofType: nil)
            let rendered = Self.render(pill: pill, traits: traits, maxWidth: maxWidth)
            image = rendered.image
            bounds = rendered.bounds
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("PillAttachment is never archived")
        }

        /// Draws the chip: `r.pill` corners, state fill, state text, middle truncation past `maxWidth`.
        @MainActor
        static func render(
            pill: Pill,
            traits: UITraitCollection,
            maxWidth: CGFloat
        ) -> (image: UIImage, bounds: CGRect) {
            let font = TemplatePalette.font
            let colors = TemplatePalette.colors(for: pill.state)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            let text = NSAttributedString(string: pill.expression.isEmpty ? " " : pill.expression, attributes: [
                .font: font,
                .foregroundColor: colors.text.resolvedColor(with: traits),
                .paragraphStyle: paragraph,
            ])
            let textWidth = ceil(text.size().width)
            let width = min(textWidth + 2 * horizontalPadding, max(maxWidth, 24))
            let height = ceil(font.lineHeight) + 2 * verticalPadding
            let size = CGSize(width: width, height: height)
            let format = UIGraphicsImageRendererFormat(for: traits)
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                let chip = UIBezierPath(
                    roundedRect: CGRect(origin: .zero, size: size),
                    cornerRadius: DesignTokens.Radius.pill
                )
                colors.fill.resolvedColor(with: traits).setFill()
                chip.fill()
                text.draw(
                    with: CGRect(
                        x: horizontalPadding,
                        y: verticalPadding,
                        width: width - 2 * horizontalPadding,
                        height: ceil(font.lineHeight)
                    ),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    context: nil
                )
            }
            // Sit the chip's text baseline on the line's baseline.
            let bounds = CGRect(x: 0, y: font.descender - verticalPadding, width: width, height: height)
            return (image, bounds)
        }
    }
#endif
