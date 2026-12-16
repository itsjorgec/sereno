// DesignTokens+WebhookListen — the sizes of the Webhook trigger's "Test requests" section (D-180, mockup 13).

import CoreGraphics
import Foundation

extension DesignTokens.Metrics {
    /// The requests list (D-180): a 22 pt column title line, 28 pt rows, six visible before it scrolls.
    enum WebhookListen {
        static let titleHeight: CGFloat = DesignTokens.Metrics.denseControlHeight
        static let rowHeight: CGFloat = DesignTokens.Metrics.rowHeight
        static let visibleRows = 6
        /// Column widths; From takes what is left.
        static let timeColumn: CGFloat = 78
        static let methodColumn: CGFloat = 46
        static let sizeColumn: CGFloat = 50
        static let answerColumn: CGFloat = 112
        /// The header and query name column in the detail.
        static let nameColumn: CGFloat = 120
        /// The dashed outline of "Waiting for a request…".
        static let dash: [CGFloat] = [4, 3]
        /// The listening dot's pulse period (the running badge's 1 s, DESIGN §3).
        static let pulsePeriod: TimeInterval = 1
        /// The dot's pulse: lowest opacity.
        static let pulseLowOpacity: Double = 0.35
        /// The stopped ring's line width.
        static let ringWidth: CGFloat = 1.5

        /// The list's height for `count` rows: the title line and at most six rows.
        static func listHeight(rows count: Int) -> CGFloat {
            titleHeight + CGFloat(min(max(count, 1), visibleRows)) * rowHeight
        }
    }
}
