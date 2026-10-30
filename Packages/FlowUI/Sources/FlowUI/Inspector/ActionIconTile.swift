// ActionIconTile — the 26 pt category-tinted glyph tile of the inspector header (DESIGN §8), shared with the
// tray hover card (D-52).

import FlowEngine
import SwiftUI

struct ActionIconTile: View {
    let type: ActionType

    var body: some View {
        Image(systemName: ActionSymbols.name(for: type))
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsMD,
                weight: DesignTokens.Typography.weightSemibold
            ))
            .foregroundStyle(DesignTokens.Colors.category(type.category))
            .frame(width: InspectorMetrics.iconTile, height: InspectorMetrics.iconTile)
            .background(
                DesignTokens.Colors.category(type.category).opacity(InspectorMetrics.iconTileTint),
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .accessibilityHidden(true)
    }
}
