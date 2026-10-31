// LineChartPanel — one line per series over a date, number or text x (ADR 0031 §4). Series colours follow D-67
// in order; a legend shows when there is more than one series. No animated transitions under Reduce Motion;
// Charts' audio graph stays on.

import Charts
import SwiftUI

struct LineChartPanel: View {
    let line: PanelData.Line
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var xName: String {
        line.xColumn ?? "Row"
    }

    var body: some View {
        Chart {
            ForEach(line.series) { series in
                ForEach(Array(series.points.enumerated()), id: \.offset) { _, point in
                    mark(point, series: series.name)
                }
            }
        }
        .chartForegroundStyleScale(
            domain: line.series.map(\.name), range: PanelPalette.colors(count: line.series.count)
        )
        .chartLegend(line.series.count > 1 ? .visible : .hidden)
        .modifier(PanelChartAxes())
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

#Preview("Line") {
    ControlPreviewPair {
        LineChartPanel(line: PanelPreviewData.line)
            .frame(height: 220)
    }
}
