// DrawerSlot — the runs & events drawer's place (DESIGN §9, #21; ⌘J, the Runs sidebar row opens it in
// all-Flows mode per D-26). The drawer itself is task 6.8.

import SwiftUI

struct DrawerSlot: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text("Runs & events")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(scopeText)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Spacer()
                Button {
                    model.layout.drawerOpen = false
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.shell(.icon, dense: true))
                .accessibilityLabel("Close runs drawer")
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(height: DesignTokens.Metrics.rowHeight + DesignTokens.Spacing.sp2)
            ShellHairline()
            SectionPlaceholder(
                symbol: "clock.arrow.circlepath",
                title: "Runs",
                message: "The runs drawer arrives in wave 2."
            )
        }
        .background(DesignTokens.Colors.surface)
    }

    private var scopeText: String {
        switch model.drawerScope {
        case .allFlows: "All Flows"
        case .openFlow: model.document?.flow.name ?? "No Flow open"
        }
    }
}

#Preview("Drawer") {
    DrawerSlot(model: ShellPreview.model())
        .frame(width: ShellMetrics.minimumWindow.width, height: PaneLayout.drawerDefault)
}
