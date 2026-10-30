// ActionIconTile — the 26 pt category-tinted glyph tile of the inspector header (DESIGN §8), shared with the
// tray hover card (D-52) and, at the row size, the ⌘K palette's action rows (D-59).

import FlowEngine
import SwiftUI

struct ActionIconTile: View {
    let type: ActionType
    /// The tile's side; the inspector header and hover card use the 26 pt default.
    var size: CGFloat = InspectorMetrics.iconTile
    /// The glyph's point size.
    var glyphSize: CGFloat = DesignTokens.Typography.fsMD

    var body: some View {
        Image(systemName: ActionSymbols.name(for: type))
            .font(DesignTokens.Typography.ui(glyphSize, weight: DesignTokens.Typography.weightSemibold))
            .foregroundStyle(DesignTokens.Colors.category(type.category))
            .frame(width: size, height: size)
            .background(
                DesignTokens.Colors.category(type.category).opacity(InspectorMetrics.iconTileTint),
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .accessibilityHidden(true)
    }
}
