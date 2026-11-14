// LineChartPanel — one line per series over a date, number or text x (ADR 0031 §4). Series colours follow D-67
// in legend order; with several series our own legend sits under the plot and toggles series (D-120). Hover shows a
// `border` hairline guide at the nearest x, a dot on each series there and the callout (`ChartHover.swift`); the
// lookup is `PanelData.Line.hoverIndex`, built once per result. No animated transitions under Reduce Motion;
// Charts' audio graph stays on.
//
// Performance (dash-perf, 2026-11-14): the marks live in `LineChartPlot`, an `Equatable` view keyed on the line,
// the hidden series and the hover model, and its body never reads the hover. The guide, dots and callout are drawn
// by `LineHoverLayer` in the chart's overlay, placed with the `ChartProxy`, so a pointer move redraws only that layer
// (an 1,800-point chart rebuilt all its marks on every move before: about 23 ms a move).

import Charts
import SwiftUI

struct LineChartPanel: View, Equatable {
    let line: PanelData.Line
    @State private var hidden: Set<String> = []
    @State private var hover: LineHoverModel

    /// The data only: the hover and the hidden series are this view's own state.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.line == rhs.line
    }

    /// `hover` lets a test drive the pointer; the card leaves it `nil`.
    init(line: PanelData.Line, hover: LineHoverModel? = nil) {
        self.line = line
        _hover = State(initialValue: hover ?? LineHoverModel())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            LineChartPlot(line: line, hidden: hidden, hover: hover)
                .equatable()
            ChartLegendView(names: line.series.map(\.name), hidden: $hidden)
        }
    }
}

/// The chart and its marks. Its body reads the line and the hidden series only; the hover reaches the overlay
/// through the model, so a pointer move never re-runs this body.
struct LineChartPlot: View, Equatable {
    let line: PanelData.Line
    let hidden: Set<String>
    let hover: LineHoverModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hover === rhs.hover && lhs.hidden == rhs.hidden && lhs.line == rhs.line
    }

    private var xName: String {
        line.xColumn ?? "Row"
    }

    var body: some View {
        #if DEBUG
            let _ = DashboardProbe.hit(.lineCharts) // swiftlint:disable:this redundant_discardable_let
        #endif
        Chart {
            ForEach(ChartLegend.visible(line, hidden: hidden)) { series in
                ForEach(Array(series.points.enumerated()), id: \.offset) { _, point in
                    mark(point, series: series.name)
                }
            }
        }
        .chartForegroundStyleScale(
            domain: line.series.map(\.name), range: PanelPalette.colors(count: line.series.count)
        )
        .chartLegend(.hidden)
        .modifier(PanelChartAxes())
        .chartOverlay { proxy in
            LineHoverLayer(line: line, hidden: hidden, hover: hover, proxy: proxy)
        }
        .transaction {
            if reduceMotion {
                $0.animation = nil
            }
        }
        .tokenAnimation(DesignTokens.Motion.base, value: line)
        .accessibilityLabel(PanelText.summary(.line(line)))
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

/// The hover over a line chart's plot (D-120): a `border` hairline guide at the hovered x, a dot on each shown
/// series there (its palette colour, `chartHoverDot` across) and the callout beside the guide, top-aligned and kept
/// inside the plot (`ChartCallout.calloutX`). Positions come from the `ChartProxy`, so they match the marks.
struct LineHoverLayer: View {
    let line: PanelData.Line
    let hidden: Set<String>
    let hover: LineHoverModel
    let proxy: ChartProxy

    var body: some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { geometry in
                #if DEBUG
                    let _ = DashboardProbe.hit(.lineHovers) // swiftlint:disable:this redundant_discardable_let
                #endif
                if let entry = hover.entry, let anchor = proxy.plotFrame,
                   let callout = ChartCallout.line(line, entry: entry, hidden: hidden),
                   let guideX = xPosition(line.hoverIndex.entries[entry].x)
                {
                    let plot = geometry[anchor]
                    marks(callout: callout, x: plot.minX + guideX, plot: plot)
                }
            }
            .allowsHitTesting(false)
            ChartHoverSurface(proxy: proxy) { pointer in
                let entry = pointer.flatMap { entry(at: $0.x) }
                if entry != hover.entry {
                    hover.entry = entry
                }
                if let pointer, pointer.side != hover.side {
                    hover.side = pointer.side
                }
            }
        }
    }

    @ViewBuilder
    private func marks(callout: ChartCallout, x: CGFloat, plot: CGRect) -> some View {
        Rectangle()
            .fill(DesignTokens.Colors.border)
            .frame(width: DesignTokens.Metrics.hairline, height: plot.height)
            .position(x: x, y: plot.midY)
        ForEach(callout.rows) { row in
            if let y = proxy.position(forY: row.value) {
                Circle()
                    .fill(PanelPalette.color(for: row.colorIndex))
                    .frame(width: DesignTokens.Metrics.chartHoverDot, height: DesignTokens.Metrics.chartHoverDot)
                    .position(x: x, y: plot.minY + y)
            }
        }
        ChartCallout.Placement(guideX: x, side: hover.side, plot: plot, spacing: DesignTokens.Spacing.sp2) {
            ChartCalloutView(callout: callout)
        }
    }

    /// The hovered x from the plot's leading edge, as the chart places it.
    private func xPosition(_ x: PanelData.XValue) -> CGFloat? {
        switch x {
        case let .date(date): proxy.position(forX: date)
        case let .number(number): proxy.position(forX: number)
        case let .text(text): proxy.position(forX: text)
        }
    }

    /// The hover entry under `x` (points from the plot's leading edge).
    private func entry(at x: CGFloat) -> Int? {
        let index = line.hoverIndex
        switch line.xKind {
        case .date: return proxy.value(atX: x, as: Date.self).flatMap { index.nearest(to: $0.timeIntervalSince1970) }
        case .number: return proxy.value(atX: x, as: Double.self).flatMap { index.nearest(to: $0) }
        case .text: return proxy.value(atX: x, as: String.self).flatMap { index.entry(at: .text($0)) }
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
