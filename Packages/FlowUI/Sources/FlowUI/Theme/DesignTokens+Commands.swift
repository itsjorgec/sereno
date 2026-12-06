// DesignTokens+Commands — the sizes of Settings › Commands and its sheets (D-164, D-165; ADR 0042 §7, §10).

import CoreGraphics

extension DesignTokens.Metrics {
    /// The Approve sheet: wide enough for an 80-column script in the monospace face (D-165).
    static let commandSheetWidth: CGFloat = 600
    /// The approval sheet's file view is at most 320 pt tall (D-165).
    static let commandFileMaxHeight: CGFloat = 320
    /// The diff above it in "Review changes…".
    static let commandDiffMaxHeight: CGFloat = 200
    /// The Test run output preview in the detail group.
    static let commandOutputMaxHeight: CGFloat = 220
}
