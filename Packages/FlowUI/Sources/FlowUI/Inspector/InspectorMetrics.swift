// InspectorMetrics — DESIGN §8 values the shared `DesignTokens` do not carry (the precedent is `DesignTokens.Metrics`).

import SwiftUI

/// Inspector-only measurements from DESIGN §8 and mockup 02.
enum InspectorMetrics {
    /// The category-tinted icon tile in the header (DESIGN §8: 26 pt).
    static let iconTile: CGFloat = 26
    /// The tile's category fill (DESIGN §3 icon tiles: 16 %).
    static let iconTileTint: Double = 0.16
    /// Footer height while a test result shows (Test button, TEST RESULT, common fields; D-50): default, minimum, and
    /// maximum as a fraction
    /// of the inspector (DESIGN §8). Stored under `ui.inspector.footerHeight`.
    static let footerDefault: CGFloat = 360
    static let footerMin: CGFloat = 240
    static let footerMaxFraction: CGFloat = 0.6
    /// Dense control height inside panels (DESIGN §2.5: 22 pt).
    static let denseRow: CGFloat = 22
    /// The label column of `LabeledRow` plus its gap, for help lines aligned under the control.
    @MainActor static var controlInset: CGFloat {
        LabeledRow<EmptyView>.labelWidth + DesignTokens.Spacing.sp2
    }
}
