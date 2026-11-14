// LineChartPanel — one line per series over a date, number or text x (ADR 0031 §4). Series colours follow D-67
// in legend order; with several series our own legend sits under the plot and toggles series (D-120). Hover shows a
// `border` hairline guide at the nearest x, a dot on each series there and the callout (`ChartHover.swift`); the
// lookup is `PanelData.Line.hoverIndex`, built once per result. No animated transitions under Reduce Motion;
// Charts' audio graph stays on.

import Charts
import SwiftUI

struct LineChartPanel: View {
    let line: PanelData.Line
    @State private var hidden: Set<String> = []
    @State private var hover: LineHoverModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(line: PanelData.Line, hover: LineHoverModel? = nil) {
        self.line = line
        _hover = State(initialValue: hover ?? LineHoverModel())
    }

    private var hovered: Int? {
        hover.entry
    }

    private var side: ChartCallout.Side {
        hover.side
    }

    private var xName: String {
        line.xColumn ?? "Row"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            chart
            ChartLegendView(names: line.series.map(\.name), hidden: $hidden)
        }
    }

    private var chart: some View {
        #if DEBUG
            _ = DashboardProbe.hit(.lineCharts)
        #endif
        let visible = ChartLegend.visible(line, hidden: hidden)
        let callout = hovered.flatMap { ChartCallout.line(line, entry: $0, hidden: hidden) }
        return Chart {
            ForEach(visible) { series in
                ForEach(Array(series.points.enumerated()), id: \.offset) { _, point in
                    mark(point, series: series.name)
                }
            }
            if let hovered, let callout {
                hoverMarks(entry: hovered, callout: callout)
            }
        }
        .chartForegroundStyleScale(
            domain: line.series.map(\.name), range: PanelPalette.colors(count: line.series.count)
        )
        .chartLegend(.hidden)
        .modifier(PanelChartAxes())
        .chartOverlay { proxy in
            ChartHoverSurface(proxy: proxy) { pointer in
                setHovered(pointer.flatMap { entry(at: $0.x, proxy: proxy) })
                if let pointer, pointer.side != side {
                    hover.side = pointer.side
                }
            }
        }
        .transaction {
            if reduceMotion {
                $0.animation = nil
            }
        }
        .tokenAnimation(DesignTokens.Motion.base, value: line)
        .accessibilityLabel(PanelText.summary(.line(line)))
    }

    private func setHovered(_ entry: Int?) {
        if entry != hovered {
            hover.entry = entry
        }
    }

    /// The hover entry under `x` (points from the plot's leading edge).
    private func entry(at x: CGFloat, proxy: ChartProxy) -> Int? {
        let index = line.hoverIndex
        switch line.xKind {
        case .date: return proxy.value(atX: x, as: Date.self).flatMap { index.nearest(to: $0.timeIntervalSince1970) }
        case .number: return proxy.value(atX: x, as: Double.self).flatMap { index.nearest(to: $0) }
        case .text: return proxy.value(atX: x, as: String.self).flatMap { index.entry(at: .text($0)) }
        }
    }

    @ChartContentBuilder
    private func hoverMarks(entry: Int, callout: ChartCallout) -> some ChartContent {
        let item = line.hoverIndex.entries[entry]
        guide(item.x)
            .foregroundStyle(DesignTokens.Colors.border)
            .lineStyle(StrokeStyle(lineWidth: DesignTokens.Metrics.hairline))
            .annotation(
                position: side == .trailing ? .trailing : .leading, alignment: .top,
                spacing: DesignTokens.Spacing.sp2,
                overflowResolution: AnnotationOverflowResolution(x: .fit(to: .plot), y: .fit(to: .plot))
            ) {
                ChartCalloutView(callout: callout)
            }
        ForEach(callout.rows) { row in
            dot(item.x, value: row.value)
                .foregroundStyle(by: .value("Series", row.name))
                .symbolSize(DesignTokens.Metrics.chartHoverDot * DesignTokens.Metrics.chartHoverDot)
        }
    }

    private func guide(_ x: PanelData.XValue) -> RuleMark {
        switch x {
        case let .date(date): RuleMark(x: .value(xName, date))
        case let .number(number): RuleMark(x: .value(xName, number))
        case let .text(text): RuleMark(x: .value(xName, text))
        }
    }

    private func dot(_ x: PanelData.XValue, value: Double) -> PointMark {
        switch x {
        case let .date(date): PointMark(x: .value(xName, date), y: .value("Value", value))
        case let .number(number): PointMark(x: .value(xName, number), y: .value("Value", value))
        case let .text(text): PointMark(x: .value(xName, text), y: .value("Value", value))
        }
    }

    @ChartContentBuilder
    private func mark(_ point: PanelData.Line.Point, series: String) -> some ChartContent {
        switch point.x {
        case let .date(date):
            LineMark(x: .value(xName, date), y: .value("Value", point.value), series: .value("Series", series))
                .foregroundStyle(by: .value("Series", series))
        case let .number(number):
            LineMark(x: .value(xName, number), y: .value("Value", point.value), series: .value("Series", series))
                .foregroundStyle(by: .value("Series", series))
        case let .text(text):
            LineMark(x: .value(xName, text), y: .value("Value", point.value), series: .value("Series", series))
                .foregroundStyle(by: .value("Series", series))
        }
    }
}

/// The clear layer over a chart's plot that follows the pointer (`onContinuousHover`; no AppKit). It reports the
/// pointer's x from the plot's leading edge, and the callout's side, while the pointer is inside the plot, and `nil`
/// once it leaves.
struct ChartHoverSurface: View {
    struct Pointer: Equatable {
        var x: CGFloat
        var side: ChartCallout.Side
    }

    let proxy: ChartProxy
    let onMove: (Pointer?) -> Void

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(location):
                        guard let anchor = proxy.plotFrame else { return onMove(nil) }
                        let plot = geometry[anchor]
                        guard plot.contains(location) else { return onMove(nil) }
                        let x = location.x - plot.minX
                        onMove(Pointer(x: x, side: ChartCallout.side(forX: x, plotWidth: plot.width)))
                    case .ended:
                        onMove(nil)
                    }
                }
        }
        .accessibilityHidden(true)
    }
}

#Preview("Line") {
    ControlPreviewPair {
        LineChartPanel(line: PanelPreviewData.line)
            .frame(height: 220)
    }
}
