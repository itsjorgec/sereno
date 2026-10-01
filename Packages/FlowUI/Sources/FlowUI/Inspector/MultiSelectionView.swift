// MultiSelectionView — "N actions selected" with bulk Enable / Disable / Delete (DESIGN §8 "Multi-select",
// mockup 01), each one undoable edit through the document.

import FlowEngine
import SwiftUI

struct MultiSelectionView: View {
    let document: EditorDocument
    let actions: [Action]

    var body: some View {
        let slugs = Set(actions.map(\.slug))
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("\(actions.count) actions selected")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(summary)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                SecondaryButton("Enable") { document.setEnabled(true, for: slugs) }
                    .disabled(actions.allSatisfy(\.enabled))
                SecondaryButton("Disable") { document.setEnabled(false, for: slugs) }
                    .disabled(!actions.contains(where: \.enabled))
                SecondaryButton("Delete") { document.deleteActions(slugs, reconnecting: true) }
            }
        }
        .padding(DesignTokens.Spacing.sp4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "3 enabled · 1 disabled".
    private var summary: String {
        let enabled = actions.count { $0.enabled }
        return "\(enabled) enabled · \(actions.count - enabled) disabled"
    }
}
