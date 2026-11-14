// ChartHoverTests — the pure parts of D-120: the hover indexes (nearest x at the edges, between points, with gaps,
// with a series missing a point, over bucketed series), the callout content, the legend order for options series
// and split series, visibility toggling, `series_by` explicit vs inferred, the table row cap and its wording, and
// ⌘D is not a grid key. The pointer itself (a `ChartProxy` turning a plot location into an x) needs a live chart; the
// tests start from that x.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import SwiftUI
import Testing

@MainActor
@Suite("Chart hover, legend and series by column (D-120)")
struct ChartHoverTests {
    private static let enUS = Locale(identifier: "en_US")
    private static let chicago = TimeZone(identifier: "America/Chicago") ?? .gmt

    private func result(_ columns: [(String, ColumnType)], _ rows: [[JSONValue]]) -> QueryResult {
        QueryResult(
            columns: columns.map { QueryResult.Column(name: $0.0, type: $0.1) }, rows: rows, isTruncated: false,
            duration: .zero
        )
    }

    private func line(_ result: QueryResult, _ options: LineOptions) -> PanelData.Line? {
        guard case let .line(line) = PanelData.make(result, options: .line(options), locale: Self.enUS).content else {
            return nil
        }
        return line
    }

    private func bar(_ result: QueryResult, _ options: BarOptions) -> PanelData.Bar? {
        guard case let .bar(bar) = PanelData.make(result, options: .bar(options), locale: Self.enUS).content else {
            return nil
        }
        return bar
    }

    private func series(_ name: String, _ points: [(Double, Double)]) -> PanelData.Line.Series {
        PanelData.Line.Series(
            name: name, points: points.map { .init(x: .number($0.0), value: $0.1) }, isBucketed: false
        )
    }

    // MARK: Hover index

    @Test("nearest x: the left edge, the right edge, between two points (a tie goes left), past both ends")
    func nearestEdges() {
        let index = LineHoverIndex(series: [series("a", [(0, 1), (10, 2), (20, 3)])])
        #expect(index.nearest(to: 0) == 0)
        #expect(index.nearest(to: 20) == 2)
        #expect(index.nearest(to: -50) == 0)
        #expect(index.nearest(to: 99) == 2)
        #expect(index.nearest(to: 4) == 0)
        #expect(index.nearest(to: 6) == 1)
        #expect(index.nearest(to: 5) == 0, "halfway goes left")
        #expect(index.nearest(to: 14.9) == 1)
        #expect(LineHoverIndex(series: []).nearest(to: 3) == nil)
    }

    @Test("gaps and a series missing a point: every x of any series, nil where a series has none")
    func gapsAndMissing() {
        let index = LineHoverIndex(series: [
            series("a", [(0, 1), (100, 2)]),
            series("b", [(0, 5), (50, 6), (100, 7)]),
        ])
        #expect(index.entries.map(\.x) == [.number(0), .number(50), .number(100)])
        #expect(index.entries[1].values == [nil, 6])
        #expect(index.nearest(to: 30) == 1, "across a's gap the nearest x is b's 50")
        #expect(index.nearest(to: 80) == 2)
    }

    @Test("dates are ordered by time; text x is looked up by label in first-seen order")
    func datesAndText() throws {
        let start = Date(timeIntervalSince1970: 1_793_400_000)
        let dated = PanelData.Line.Series(name: "a", points: [
            .init(x: .date(start.addingTimeInterval(120)), value: 2), .init(x: .date(start), value: 1),
        ], isBucketed: false)
        let index = LineHoverIndex(series: [dated])
        #expect(index.entries.map(\.x) == [.date(start), .date(start.addingTimeInterval(120))])
        #expect(index.nearest(to: start.timeIntervalSince1970 + 100) == 1)

        let text = try #require(line(
            result([("day", .text), ("v", .number)], [["Tue", 2], ["Mon", 1]]), LineOptions()
        ))
        #expect(text.hoverIndex.entry(at: .text("Mon")) != nil)
        #expect(text.hoverIndex.entry(at: .text("Sun")) == nil)
        #expect(text.hoverIndex.nearest(to: 0) == nil, "text has no positions")
    }

    @Test("bucketed series keep hover x values that exist in the bucketed data")
    func bucketed() throws {
        let rows: [[JSONValue]] = (0 ..< 1000).map { [.number(Double($0)), .number(Double($0 % 7))] }
        let data = try #require(line(result([("x", .number), ("v", .number)], rows), LineOptions(x: "x")))
        #expect(data.series[0].isBucketed)
        let drawn = Set(data.series[0].points.map(\.x))
        #expect(data.hoverIndex.entries.count == data.series[0].points.count)
        #expect(data.hoverIndex.entries.allSatisfy { drawn.contains($0.x) })
        let near = try #require(data.hoverIndex.nearest(to: 333.3))
        #expect(drawn.contains(data.hoverIndex.entries[near].x))
    }

    // MARK: Callout

    @Test("line callout: date title in the Mac's locale and zone, rows by value descending, hidden left out")
    func lineCallout() throws {
        let at = try #require(StoreTimestamp.date(from: "2026-11-12T21:40:00.000Z"))
        let stamp = StoreTimestamp.string(from: at)
        let data = try #require(line(
            result([("at", .datetime), ("room", .text), ("v", .number)], [
                [.string(stamp), "Bath", 41.25], [.string(stamp), "Bed", 1234.5], [.string(stamp), "Hall", 50],
            ]),
            LineOptions(x: "at", series: ["v"], seriesBy: "room")
        ))
        let callout = try #require(ChartCallout.line(data, entry: 0, locale: Self.enUS, timeZone: Self.chicago))
        #expect(callout.title.contains("Nov 12, 2026"))
        #expect(callout.title.contains("3:40"))
        #expect(callout.rows.map(\.name) == ["Bed", "Hall", "Bath"])
        #expect(callout.rows.map(\.valueText) == ["1,234.5", "50", "41.25"])
        #expect(callout.rows.map(\.colorIndex) == [1, 2, 0], "colours stay with the legend slot")
        let hidden = try #require(ChartCallout.line(data, entry: 0, hidden: ["Bed"], locale: Self.enUS))
        #expect(hidden.rows.map(\.name) == ["Hall", "Bath"])
        #expect(ChartCallout.line(data, entry: 0, hidden: ["Bed", "Hall", "Bath"]) == nil)
        #expect(ChartCallout.line(data, entry: 9) == nil)
    }

    @Test("callout x text: numbers formatted like the axis, text as is; one row is not sorted")
    func calloutText() throws {
        #expect(ChartCallout.xText(.number(1234.5), locale: Self.enUS) == "1,234.5")
        #expect(ChartCallout.xText(.text("Kitchen")) == "Kitchen")
        let index = LineHoverIndex(series: [series("a", [(1, 2)])])
        let only = PanelData.Line(xColumn: "x", xKind: .number, series: [series("a", [(1, 2)])])
        #expect(index == only.hoverIndex)
        let callout = try #require(ChartCallout.line(only, entry: 0, locale: Self.enUS))
        #expect(callout.title == "1")
        #expect(callout.rows.map(\.valueText) == ["2"])
    }

    @Test("bar callout: the category and its value; split bars list every series there")
    func barCallout() throws {
        let single = try #require(bar(
            result([("room", .text), ("humidity", .number)], [["Bath", 61.4], ["Bed", 47.9]]), BarOptions()
        ))
        let callout = try #require(ChartCallout.bar(single, category: "Bed", locale: Self.enUS))
        #expect(callout.title == "Bed")
        #expect(callout.rows.map(\.name) == ["humidity"])
        #expect(callout.rows.map(\.valueText) == ["47.9"])
        #expect(ChartCallout.bar(single, category: "Attic") == nil)

        let split = try #require(bar(
            result([("day", .text), ("room", .text), ("v", .number)], [
                ["Mon", "Bath", 1], ["Mon", "Bed", 3], ["Tue", "Bath", 2],
            ]),
            BarOptions(x: "day", y: "v", seriesBy: "room")
        ))
        let monday = try #require(ChartCallout.bar(split, category: "Mon", locale: Self.enUS))
        #expect(monday.rows.map(\.name) == ["Bed", "Bath"])
        #expect(monday.rows.map(\.colorIndex) == [1, 0])
        #expect(ChartCallout.bar(split, category: "Mon", hidden: ["Bed"])?.rows.map(\.name) == ["Bath"])
    }

    @Test("the callout sits right of the guide in the plot's left half and left of it in the right half")
    func calloutSide() {
        #expect(ChartCallout.side(forX: 10, plotWidth: 300) == .trailing)
        #expect(ChartCallout.side(forX: 150, plotWidth: 300) == .trailing)
        #expect(ChartCallout.side(forX: 151, plotWidth: 300) == .leading)
    }

    @Test("the overlay callout sits spacing beside the guide and is kept inside the plot")
    func calloutX() {
        let plot = CGRect(x: 40, y: 0, width: 300, height: 200)
        let x = { (guide: CGFloat, side: ChartCallout.Side) in
            ChartCallout.calloutX(guideX: guide, width: 100, side: side, spacing: 8, plot: plot)
        }
        #expect(x(100, .trailing) == 108)
        #expect(x(300, .leading) == 192)
        // Past the trailing edge (340): pulled in so it ends there; past the leading edge: starts there.
        #expect(x(300, .trailing) == 240)
        #expect(x(60, .leading) == 40)
        // Wider than the plot: starts at the plot's leading edge.
        #expect(ChartCallout.calloutX(guideX: 100, width: 400, side: .trailing, spacing: 8, plot: plot) == 40)
    }

    // MARK: Legend and series by column

    @Test("legend order: options series in options order, with or without a NULL in the first row")
    func legendOptionsOrder() throws {
        let data = try #require(line(
            result([("x", .number), ("a", .number), ("b", .number)], [[1, nil, 2], [2, 3, 4]]),
            LineOptions(x: "x", series: ["b", "a"])
        ))
        #expect(data.series.map(\.name) == ["b", "a"])
        let inferred = try #require(line(
            result([("x", .number), ("a", .number), ("b", .number)], [[1, nil, 2], [2, 3, 4]]),
            LineOptions(x: "x")
        ))
        #expect(inferred.series.map(\.name) == ["a", "b"], "the column order, not the first row that has a value")
        #expect(ChartLegend.items(data.series.map(\.name), hidden: ["a"]) == [
            .init(name: "b", colorIndex: 0, isHidden: false), .init(name: "a", colorIndex: 1, isHidden: true),
        ])
    }

    @Test("legend order for a split: the column's values in first-seen order, then value columns")
    func legendSplitOrder() throws {
        let data = try #require(line(
            result([("x", .number), ("room", .text), ("a", .number), ("b", .number)], [
                [1, "Kitchen", 1, 2], [1, "Bath", nil, 3], [2, "Kitchen", 4, 5], [2, "Bath", 6, nil],
            ]),
            LineOptions(x: "x", series: ["a", "b"], seriesBy: "room")
        ))
        #expect(data.series.map(\.name) == ["Kitchen · a", "Kitchen · b", "Bath · a", "Bath · b"])
    }

    @Test("legend shows for two or more series; toggling hides and shows; the data is untouched")
    func legendToggle() throws {
        #expect(!ChartLegend.isShown(seriesCount: 1))
        #expect(!ChartLegend.isShown(seriesCount: 0))
        #expect(ChartLegend.isShown(seriesCount: 2))
        let data = PanelData.Line(xColumn: "x", xKind: .number, series: [series("a", [(1, 1)]), series("b", [(1, 2)])])
        let copy = data
        var hidden = ChartLegend.toggled([], "a")
        #expect(hidden == ["a"])
        #expect(ChartLegend.visible(data, hidden: hidden).map(\.name) == ["b"])
        #expect(data == copy)
        hidden = ChartLegend.toggled(hidden, "a")
        #expect(hidden.isEmpty)
        #expect(ChartLegend.visible(data, hidden: hidden).map(\.name) == ["a", "b"])
        let bars = try #require(bar(
            result([("d", .text), ("r", .text), ("v", .number)], [["Mon", "A", 1], ["Mon", "B", 2]]),
            BarOptions(seriesBy: "r")
        ))
        #expect(ChartLegend.visible(bars, hidden: ["A"]).map(\.series) == ["B"])
        #expect(bars.points.count == 2)
    }

    @Test("series_by explicit overrides inference; nil keeps it; a missing column is reported")
    func seriesByExplicit() throws {
        let rows: [[JSONValue]] = [[1, "Bath", "Up", 5], [1, "Bed", "Down", 6], [2, "Bath", "Up", 7]]
        let columns: [(String, ColumnType)] = [("x", .number), ("room", .text), ("floor", .text), ("v", .number)]
        let inferred = try #require(line(result(columns, rows), LineOptions(x: "x")))
        #expect(inferred.series.map(\.name) == ["Bath", "Bed"], "inference takes the first other text column")
        let explicit = try #require(line(result(columns, rows), LineOptions(x: "x", seriesBy: "floor")))
        #expect(explicit.series.map(\.name) == ["Up", "Down"])
        let missing = PanelData.make(result(columns, rows), options: .line(LineOptions(seriesBy: "zone")))
        #expect(missing.problem == .columnNotFound("zone"))
        let missingBar = PanelData.make(result(columns, rows), options: .bar(BarOptions(seriesBy: "zone")))
        #expect(missingBar.problem == .columnNotFound("zone"))
    }

    @Test("a bar without series_by is one bar per row; with it, side-by-side series in first-seen order")
    func barSeries() throws {
        let rows: [[JSONValue]] = [["Mon", "Bed", 1], ["Mon", "Bath", 2], ["Tue", "Bed", 3]]
        let columns: [(String, ColumnType)] = [("day", .text), ("room", .text), ("v", .number)]
        let plain = try #require(bar(result(columns, rows), BarOptions()))
        #expect(plain.seriesColumn == nil)
        #expect(plain.series == ["v"])
        #expect(plain.points.map(\.category) == ["Mon", "Mon", "Tue"])
        let split = try #require(bar(result(columns, rows), BarOptions(x: "day", seriesBy: "room")))
        #expect(split.seriesColumn == "room")
        #expect(split.series == ["Bed", "Bath"])
        #expect(split.points.map(\.series) == ["Bed", "Bath", "Bed"])
        #expect(split.hoverIndex.points(in: "Mon") == [0, 1])
    }

    @Test("the humidity sample's line splits by room explicitly")
    func humiditySample() throws {
        let line = try #require(Dashboard.humidityPanels().last)
        #expect(line.options == .line(LineOptions(x: "bucket", series: ["humidity"], seriesBy: "room")))
        let shaped = try #require(self.line(PanelPreviewData.hourly, LineOptions(x: "hour", seriesBy: "room")))
        #expect(shaped.series.map(\.name) == ["Bathroom", "Bedroom", "Kitchen"])
    }

    // MARK: Table cap

    @Test("a 1,000-row table draws 200 and says so; 50 rows are unchanged")
    func tableCap() {
        let thousand = Array(0 ..< 1000)
        #expect(PanelText.drawnRows(thousand).count == DesignTokens.Metrics.dashboardTableRows)
        #expect(Array(PanelText.drawnRows(thousand.reversed())).first == 999, "the cut follows the sort")
        #expect(PanelText.drawnRows(Array(0 ..< 50)).count == 50)
        let now = Date(timeIntervalSince1970: 100)
        #expect(PanelText.footer(updatedAt: now, now: now, rowCount: 1000, isTable: true)
            == "Updated just now · first 200 of 1,000 rows")
        #expect(PanelText.footer(updatedAt: now, now: now, rowCount: 50, isTable: true) == "Updated just now · 50 rows")
        #expect(PanelText.footer(updatedAt: now, now: now, rowCount: 1000) == "Updated just now · 1,000 rows")
        #expect(PanelText.showing(1000) == "Showing 200 of 1,000 rows")
        #expect(PanelText.showing(200) == nil)
        #expect(PanelEditorModel.sqlHelp.hasSuffix("capped at 1000 rows; add LIMIT for fewer."))
    }

    @Test("a table result knows it is one, for the footer")
    func tableFlag() {
        let data = PanelData.make(result([("a", .number)], [[1]]), options: .table)
        #expect(data.isTable)
        #expect(!PanelData.make(result([("a", .number)], [[1]]), options: .stat(StatOptions())).isTable)
    }

    // MARK: ⌘D

    @Test("the grid has no bare-letter key: d is nothing (⌘D is the menu bar's Duplicate)")
    func noLetterKey() {
        typealias Grid = DashboardGridView<EmptyView>
        #expect(Grid.gridKey("d") == nil)
    }

    @Test("bars are all full at rest; while hovering, other categories dim and the hovered one stays full")
    func barOpacity() {
        #expect(BarChartPanel.opacity(category: "Mon", hovered: nil) == 1)
        #expect(BarChartPanel.opacity(category: "Mon", hovered: "Mon") == 1)
        #expect(BarChartPanel.opacity(category: "Tue", hovered: "Mon") == DesignTokens.Metrics.chartBarDimmedOpacity)
    }
}
