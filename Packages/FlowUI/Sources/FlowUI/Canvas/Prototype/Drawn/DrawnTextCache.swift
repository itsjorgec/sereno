// DrawnTextCache — CoreText lines for node names, subtitles, footers and port labels, shaped and truncated once
// per (text, appearance) so the drawn renderer (ADR 0015 option B) never re-shapes text per frame (DESIGN §3).

#if canImport(UIKit)
    import CoreText
    import FlowEngine
    import UIKit

    /// The shaped lines of one node and their node-local baselines (DESIGN §3: name 13 semibold, middle
    /// truncation; subtitle 11 secondary, tail truncation; footer 11 secondary).
    struct DrawnNodeText {
        let name: CTLine
        let subtitle: CTLine
        let footer: CTLine?
        let nameBaseline: CGFloat
        let subtitleBaseline: CGFloat
        let footerBaseline: CGFloat
        /// Typographic widths, for greeked bars at low zoom.
        let nameWidth: CGFloat
        let subtitleWidth: CGFloat
        let footerWidth: CGFloat
    }

    /// Owns every `CTLine` the canvas draws. Keyed by node index; an entry is rebuilt only when that node's
    /// strings change or the appearance does.
    @MainActor
    final class DrawnTextCache {
        private struct Key: Equatable {
            var name: String
            var subtitle: String
            var footer: String?
        }

        private let nameFont = UIFont.systemFont(ofSize: DrawnMetrics.nameSize, weight: .semibold) as CTFont
        private let subtitleFont = UIFont.systemFont(ofSize: DrawnMetrics.subtitleSize) as CTFont
        private let labelFont = UIFont.systemFont(ofSize: DrawnMetrics.portLabelSize, weight: .medium) as CTFont
        private var primary: CGColor
        private var secondary: CGColor
        private var danger: CGColor
        private var entries: [Int: (key: Key, text: DrawnNodeText)] = [:]
        private var portLabels: [FlowEngine.Port: CTLine] = [:]

        init(palette: DrawnPalette) {
            primary = palette.textPrimary
            secondary = palette.textSecondary
            danger = palette.danger
        }

        /// Drops every line; the next frame re-shapes lazily with the new colours.
        func reset(palette: DrawnPalette) {
            primary = palette.textPrimary
            secondary = palette.textSecondary
            danger = palette.danger
            entries.removeAll(keepingCapacity: true)
            portLabels.removeAll()
        }

        func text(for index: Int, node: CanvasNode) -> DrawnNodeText {
            let key = Key(name: node.name, subtitle: node.subtitle, footer: node.footer)
            if let entry = entries[index], entry.key == key {
                return entry.text
            }
            let text = makeText(key)
            entries[index] = (key, text)
            return text
        }

        /// The label under an output port (`true`, `false`, `error`; DESIGN §3).
        func portLabel(_ port: FlowEngine.Port) -> CTLine {
            if let line = portLabels[port] {
                return line
            }
            let color = port == .error ? danger : secondary
            let line = makeLine(port.rawValue, font: labelFont, color: color)
            portLabels[port] = line
            return line
        }

        private func makeText(_ key: Key) -> DrawnNodeText {
            let width = DrawnMetrics.titleWidth
            let name = makeLine(key.name, font: nameFont, color: primary, fitting: width, truncation: .middle)
            let subtitle = makeLine(key.subtitle, font: subtitleFont, color: secondary, fitting: width)
            let footerWidth = CanvasGeometry.nodeWidth - DrawnMetrics.contentLeft - DrawnMetrics.contentRight
            let footer = key.footer.map {
                makeLine($0, font: subtitleFont, color: secondary, fitting: footerWidth)
            }
            return DrawnNodeText(
                name: name,
                subtitle: subtitle,
                footer: footer,
                nameBaseline: baseline(font: nameFont, lineTop: DrawnMetrics.nameLineTop),
                subtitleBaseline: baseline(font: subtitleFont, lineTop: DrawnMetrics.subtitleLineTop),
                footerBaseline: baseline(font: subtitleFont, lineTop: DrawnMetrics.footerLineTop),
                nameWidth: Self.width(of: name),
                subtitleWidth: Self.width(of: subtitle),
                footerWidth: footer.map(Self.width(of:)) ?? 0
            )
        }

        /// One shaped line, truncated to `width` with an ellipsis when it does not fit.
        private func makeLine(
            _ string: String,
            font: CTFont,
            color: CGColor,
            fitting width: CGFloat = .greatestFiniteMagnitude,
            truncation: CTLineTruncationType = .end
        ) -> CTLine {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
            guard Self.width(of: line) > width else { return line }
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attributes))
            return CTLineCreateTruncatedLine(line, Double(width), truncation, token) ?? line
        }

        private func baseline(font: CTFont, lineTop: CGFloat) -> CGFloat {
            let ascent = CTFontGetAscent(font)
            let descent = CTFontGetDescent(font)
            let lineHeight = CTFontGetSize(font) * DrawnMetrics.lineHeightFactor
            return lineTop + (lineHeight - (ascent + descent)) / 2 + ascent
        }

        private static func width(of line: CTLine) -> CGFloat {
            CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
    }
#endif
