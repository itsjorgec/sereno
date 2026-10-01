// InspectorMetrics — DESIGN §8 values the shared `DesignTokens` do not carry (the precedent is `DesignTokens.Metrics`).

import SwiftUI

/// Inspector-only measurements from DESIGN §8 and mockup 02.
enum InspectorMetrics {
    /// The category-tinted icon tile in the header (DESIGN §8: 26 pt).
    static let iconTile: CGFloat = 26
    /// The tile's category fill (DESIGN §3 icon tiles: 16 %).
    static let iconTileTint: Double = 0.16
    /// TEST RESULT section height: default, minimum, and maximum as a fraction of the inspector (DESIGN §8).
    static let testResultDefault: CGFloat = 220
    static let testResultMin: CGFloat = 120
    static let testResultMaxFraction: CGFloat = 0.6
    /// Dense control height inside panels (DESIGN §2.5: 22 pt).
    static let denseRow: CGFloat = 22
    /// The label column of `LabeledRow` plus its gap, for help lines aligned under the control.
    @MainActor static var controlInset: CGFloat {
        LabeledRow<EmptyView>.labelWidth + DesignTokens.Spacing.sp2
    }
}
