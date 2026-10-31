// PanelPalette — chart series colours (D-67): existing tokens in series order, repeating at reduced opacity after
// six; axes and grid lines `border`. No new colorsets.

import SwiftUI

enum PanelPalette {
    /// How many distinct tokens there are before the cycle repeats.
    static let baseCount = 6
    /// Each repeat of the cycle drops opacity by this much, down to ``minimumOpacity``.
    static let opacityStep = 0.3
    static let minimumOpacity = 0.35

    /// The token index (0 `accent`, 1 `cat.device`, 2 `cat.trigger`, 3 `cat.logic`, 4 `cat.io`, 5 `cat.data`) and
    /// the opacity for the series at `index`.
    static func slot(for index: Int) -> (token: Int, opacity: Double) {
        let index = max(0, index)
        let cycle = index / baseCount
        return (index % baseCount, max(minimumOpacity, 1 - opacityStep * Double(cycle)))
    }

    static func color(for index: Int) -> Color {
        let slot = slot(for: index)
        let base: Color = switch slot.token {
        case 0: DesignTokens.Colors.accent
        case 1: DesignTokens.Colors.catDevice
        case 2: DesignTokens.Colors.catTrigger
        case 3: DesignTokens.Colors.catLogic
        case 4: DesignTokens.Colors.catIO
        default: DesignTokens.Colors.catData
        }
        return slot.opacity < 1 ? base.opacity(slot.opacity) : base
    }

    static func colors(count: Int) -> [Color] {
        (0 ..< max(0, count)).map(color(for:))
    }
}
