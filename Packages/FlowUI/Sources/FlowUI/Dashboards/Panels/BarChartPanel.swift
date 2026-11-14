// BarChartPanel — one bar per row, value against category (ADR 0031 §4), or side-by-side bars per category split by
// the `series_by` column (D-120), with our legend under the plot when there are several series. Colours per D-67:
// bars `accent` (series colours in legend order when split), axes and grid lines `border`. Bars rest at full
// opacity; while the pointer is over a category the other categories drop to `chartBarDimmedOpacity` and the callout
// shows
// (`ChartHover.swift`), looked up in `PanelData.Bar.hoverIndex`. No animated transitions under Reduce Motion.
// Charts' audio graph stays on.

import Charts
import SwiftUI

struct BarChartPanel: View, Equatable {
    let bar: PanelData.Bar
    @State private var hidden: Set<String> = []
    @State private var hovered: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The data only: the hover and the hidden series are this view's own state.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.bar == rhs.bar
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            chart
            ChartLegendView(names: bar.series, hidden: $hidden)
        }
    }

    private var chart: some View {
        #if DEBUG
            _ = DashboardProbe.hit(.barCharts)
        #endif
        let callout = hovered.flatMap { ChartCallout.bar(bar, category: $0, hidden: hidden) }
        let calloutBar = callout.flatMap { callout in callout.rows.first?.id }
        return Chart(ChartLegend.visible(bar, hidden: hidden)) { point in
            styled(BarMark(
                x: .value(bar.categoryColumn ?? "Row", point.category),
                y: .value(bar.valueColumn, point.value)
            ), point: point)
                .cornerRadius(DesignTokens.Radius.pill)
                .opacity(Self.opacity(category: point.category, hovered: hovered))
                .annotation(
                    position: .top, alignment: .center, spacing: DesignTokens.Spacing.sp1,
                    overflowResolution: AnnotationOverflowResolution(x: .fit(to: .plot), y: .fit(to: .plot))
                ) {
                    if let callout, point.id == calloutBar {
                        ChartCalloutView(callout: callout)
                    }
                }
        }
        .chartForegroundStyleScale(domain: bar.series, range: PanelPalette.colors(count: bar.series.count))
        .chartLegend(.hidden)
        .modifier(PanelChartAxes())
        .chartOverlay { proxy in
            ChartHoverSurface(proxy: proxy) { pointer in
                let category = pointer.flatMap { proxy.value(atX: $0.x, as: String.self) }
                if category != hovered {
                    hovered = category
                }
            }
        }
        .transaction {
            if reduceMotion {
                $0.animation = nil
            }
        }
        .tokenAnimation(DesignTokens.Motion.base, value: bar)
        .accessibilityLabel(PanelText.summary(.bar(bar)))
    }

    /// Full at rest and for the hovered category; the other categories dim while one is hovered (D-120).
    static func opacity(category: String, hovered: String?) -> Double {
        hovered == nil || category == hovered ? 1 : DesignTokens.Metrics.chartBarDimmedOpacity
    }

    /// One colour without a split; with one, the series colour and a place beside the category's other bars.
    @ChartContentBuilder
    private func styled(_ mark: BarMark, point: PanelData.Bar.Point) -> some ChartContent {
        if bar.seriesColumn == nil {
            mark.foregroundStyle(PanelPalette.color(for: 0))
        } else {
            mark
                .foregroundStyle(by: .value("Series", point.series))
                .position(by: .value("Series", point.series))
        }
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
