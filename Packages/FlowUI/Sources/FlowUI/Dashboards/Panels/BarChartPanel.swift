// BarChartPanel — one bar per row, value against category (ADR 0031 §4). Colours per D-67: bars `accent`, axes and
// grid lines `border`; no animated transitions under Reduce Motion. Charts' audio graph stays on.

import Charts
import SwiftUI

struct BarChartPanel: View {
    let bar: PanelData.Bar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Chart(bar.points) { point in
            BarMark(
                x: .value(bar.categoryColumn ?? "Row", point.category),
                y: .value(bar.valueColumn, point.value)
            )
            .foregroundStyle(PanelPalette.color(for: 0))
            .cornerRadius(DesignTokens.Radius.pill)
        }
        .modifier(PanelChartAxes())
        .transaction {
            if reduceMotion {
                $0.animation = nil
            }
        }
        .tokenAnimation(DesignTokens.Motion.base, value: bar)
        .accessibilityLabel(PanelText.summary(.bar(bar)))
    }
}

/// Axes, ticks and grid lines in `border`, labels `textSecondary` at `fs.sm` (D-67).
struct PanelChartAxes: ViewModifier {
    func body(content: Content) -> some View {
        content
            .chartXAxis {
                AxisMarks { _ in
                    AxisGridLine().foregroundStyle(DesignTokens.Colors.border)
                    AxisTick().foregroundStyle(DesignTokens.Colors.border)
                    AxisValueLabel()
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            .chartYAxis {
                AxisMarks { _ in
                    AxisGridLine().foregroundStyle(DesignTokens.Colors.border)
                    AxisTick().foregroundStyle(DesignTokens.Colors.border)
                    AxisValueLabel()
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
    }
}

#Preview("Bar") {
    ControlPreviewPair {
        BarChartPanel(bar: PanelPreviewData.bar)
            .frame(height: 200)
    }
}
