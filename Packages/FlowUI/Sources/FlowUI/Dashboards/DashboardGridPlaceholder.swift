// DashboardGridPlaceholder — where the dashboard grid mounts (D-64). Until the grid view (task 8.6) replaces this
// one file, it lists the panels in grid order with their size, so the section works end to end: click selects,
// the selection shows. The seam 8.6 keeps: `DashboardGridHost(model:)`, reading `model.document` for the value,
// `isEditingLayout` and `selectedPanelID`, and calling its mutations (`movePanel`, `resizePanel`, `nudge`, `grow`,
// `deletePanel`) and `model.requestEdit(_:)`; panels (task 8.7) re-run on `model.refreshGeneration`.

import FlowEngine
import SwiftUI

struct DashboardGridHost: View {
    let model: DashboardModel

    var body: some View {
        if let document = model.document {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                    ForEach(Self.gridOrder(document.dashboard.panels)) { panel in
                        row(panel, selected: document.selectedPanelID == panel.id)
                            .onTapGesture { document.selectedPanelID = panel.id }
                    }
                }
                .padding(DesignTokens.Spacing.sp3)
            }
            .background(DesignTokens.Colors.surfaceSunken)
        }
    }

    private func row(_ panel: Panel, selected: Bool) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(panel.title.isEmpty ? DashboardDocument.untitledPanel : panel.title)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Spacer(minLength: DesignTokens.Spacing.sp2)
            Text("\(panel.visualization.rawValue) · \(panel.frame.width)×\(panel.frame.height)")
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .padding(DesignTokens.Spacing.sp3)
        .background(
            selected ? DesignTokens.Colors.surfaceActive : DesignTokens.Colors.surfaceRaised,
            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.border, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// Top to bottom, then left to right.
    static func gridOrder(_ panels: [Panel]) -> [Panel] {
        panels.sorted { ($0.frame.y, $0.frame.x) < ($1.frame.y, $1.frame.x) }
    }
}

#Preview("Dashboard grid placeholder") {
    let model = DashboardModel(
        store: InMemoryDashboardStore(dashboards: [
            Dashboard(slug: Dashboard.homeSlug, name: Dashboard.homeName, panels: Dashboard.humidityPanels()),
        ]),
        autosaveDelay: nil
    )
    ControlPreviewPair {
        DashboardGridHost(model: model)
    }
    .task { await model.load() }
}
