// PanelPlaceholderCell — a stand-in grid cell until the panel card (task 8.7, `PanelCardView`) replaces it in
// `DashboardGridHost` at integration (8.12): the card chrome of D-65 (surfaceRaised, r.panel, border hairline,
// accent ring when selected), the header with the drag grip and title, and "stat · 6×4" as the body.

import FlowEngine
import SwiftUI

struct PanelPlaceholderCell: View {
    let panel: Panel
    let context: DashboardGridCellContext

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                context.dragGrip
                Text(GridAccessibility.displayTitle(panel))
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            Text("\(panel.visualization.rawValue) · \(panel.frame.width)×\(panel.frame.height)")
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(
                    context.isSelected ? DesignTokens.Colors.accent : DesignTokens.Colors.border,
                    lineWidth: DesignTokens.Metrics.hairline
                )
        )
    }
}

#Preview("Panel placeholder cell") {
    ControlPreviewPair {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            ForEach([false, true], id: \.self) { selected in
                PanelPlaceholderCell(
                    panel: Dashboard.humidityPanels()[0],
                    context: DashboardGridCellContext(
                        isSelected: selected,
                        isEditingLayout: selected,
                        dragGrip: AnyView(
                            Image(systemName: "line.3.horizontal").foregroundStyle(DesignTokens.Colors.textTertiary)
                        )
                    )
                )
                .frame(height: DesignTokens.Metrics.dashboardRowHeight * 2)
            }
        }
    }
}
