// StatPanel — one value, large, with its unit secondary (ADR 0031 §4, D-67: `textPrimary`; thresholds in wave 2).

import SwiftUI

struct StatPanel: View {
    let stat: PanelData.Stat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
            Text(stat.text)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsXL, weight: DesignTokens.Typography.weightSemibold
                ))
                .foregroundStyle(stat.value == nil && stat.text == "—"
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .textSelection(.enabled)
            if let unit = stat.unit {
                Text(unit)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PanelText.summary(.stat(stat)))
    }
}

#Preview("Stat") {
    ControlPreviewPair {
        StatPanel(stat: PanelData.Stat(text: "48.2", unit: "%", value: 48.2, column: "humidity"))
            .frame(height: 120)
        StatPanel(stat: PanelData.Stat(text: "—", unit: nil, value: nil, column: "humidity"))
            .frame(height: 120)
    }
}
