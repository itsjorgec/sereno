// PanelDataTests — shaping a QueryResult for stat, table, bar and line: role inference, formatting, the series
// split and the Problems (ADR 0031 §4).

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Panel data")
struct PanelDataTests {
    private static let enUS = Locale(identifier: "en_US")

    private func result(_ columns: [(String, ColumnType)], _ rows: [[JSONValue]]) -> QueryResult {
        QueryResult(
            columns: columns.map { QueryResult.Column(name: $0.0, type: $0.1) }, rows: rows, isTruncated: false,
            duration: .zero
        )
    }

    private func make(_ result: QueryResult, _ options: PanelOptions) -> PanelData {
        PanelData.make(result, options: options, locale: Self.enUS)
    }

    // MARK: Problems

    @Test("no rows is a problem for every visualization, with a row count of zero")
    func noRows() {
        let empty = result([("a", .number)], [])
        for options in [PanelOptions.stat(StatOptions()), .table, .bar(BarOptions()), .line(LineOptions())] {
            let data = make(empty, options)
            #expect(data.problem == .noRows)
            #expect(data.rowCount == 0)
        }
    }

    @Test("bar and line without a numeric column say so")
    func noNumericColumn() {
        let text = result([("room", .text), ("name", .text)], [["Kitchen", "Lamp"]])
        #expect(make(text, .bar(BarOptions())).problem == .noNumericColumn)
        #expect(make(text, .line(LineOptions())).problem == .noNumericColumn)
        #expect(make(text, .bar(BarOptions(y: "name"))).problem == .noNumericColumn, "a named text y")
    }

    @Test("a named x, y or series column that is missing is reported by name")
    func columnNotFound() {
        let data = result([("room", .text), ("value", .number)], [["Kitchen", 1]])
        #expect(make(data, .bar(BarOptions(x: "hour"))).problem == .columnNotFound("hour"))
        #expect(make(data, .bar(BarOptions(y: "humidity"))).problem == .columnNotFound("humidity"))
        #expect(make(data, .line(LineOptions(x: "at"))).problem == .columnNotFound("at"))
        #expect(make(data, .line(LineOptions(series: ["value", "temp"]))).problem == .columnNotFound("temp"))
        #expect(PanelData.Problem.columnNotFound("hour").description == "Column “hour” not found")
        #expect(PanelData.Problem.noRows.description == "No rows")
    }

    // MARK: Stat

    @Test("stat is the first cell of the first row, with the panel's decimals and unit")
    func stat() {
        let data = make(
            result([("avg", .number), ("n", .number)], [[48.26, 3], [1, 1]]),
            .stat(StatOptions(unit: "%", decimals: 1))
        )
        #expect(data.content == .stat(PanelData.Stat(text: "48.3", unit: "%", value: 48.26, column: "avg")))
        #expect(data.rowCount == 2)
    }

    @Test("stat without decimals shows up to two; grouping follows the locale; text and NULL show as is")
    func statFormatting() {
        let big = make(result([("n", .number)], [[12345.678]]), .stat(StatOptions()))
        #expect(big.content == .stat(PanelData.Stat(text: "12,345.68", unit: nil, value: 12345.678, column: "n")))
        let whole = make(result([("n", .number)], [[7]]), .stat(StatOptions(unit: " ")))
        #expect(whole.content == .stat(PanelData.Stat(text: "7", unit: nil, value: 7, column: "n")))
        let text = make(result([("room", .text)], [["Kitchen"]]), .stat(StatOptions(unit: "%")))
        #expect(text.content == .stat(PanelData.Stat(text: "Kitchen", unit: "%", value: nil, column: "room")))
        let null = make(result([("avg", .text)], [[nil]]), .stat(StatOptions(unit: "%")))
        #expect(null.content == .stat(PanelData.Stat(text: "—", unit: nil, value: nil, column: "avg")))
    }

    @Test("format: fixed decimals, clamped, and the locale's separators")
    func format() {
        #expect(PanelData.format(3, decimals: 2, locale: Self.enUS) == "3.00")
        #expect(PanelData.format(3.14159, decimals: -1, locale: Self.enUS) == "3")
        #expect(PanelData.format(1234.5, decimals: nil, locale: Locale(identifier: "de_DE")) == "1.234,5")
    }

    // MARK: Table

    @Test("table passes the columns and rows through")
    func table() {
        let source = result([("a", .text), ("b", .number)], [["x", 1], ["y", 2]])
        #expect(make(source, .table).content == .table(PanelData.Table(columns: source.columns, rows: source.rows)))
    }

    // MARK: Bar

    @Test("bar infers the first text column as category and the first numeric as value; NULL values skip")
    func barInference() {
        let data = make(
            result(
                [("n", .number), ("room", .text), ("humidity", .number)],
                [[3, "Bath", 61.5], [4, "Bed", nil], [5, nil, 44]]
            ),
            .bar(BarOptions())
        )
        guard case let .bar(bar) = data.content else {
            Issue.record("not a bar")
            return
        }
        #expect(bar.categoryColumn == "room")
        #expect(bar.valueColumn == "n", "the first numeric column other than the category")
        #expect(bar.points.map(\.category) == ["Bath", "Bed", "—"])
        #expect(bar.points.map(\.value) == [3, 4, 5])
    }

    @Test("bar uses the named x and y")
    func barNamed() {
        let data = make(
            result(
                [("room", .text), ("samples", .number), ("humidity", .number)],
                [["Bath", 10, 61.5], ["Bed", 4, nil]]
            ),
            .bar(BarOptions(x: "room", y: "humidity"))
        )
        guard case let .bar(bar) = data.content else {
            Issue.record("not a bar")
            return
        }
        #expect(bar.valueColumn == "humidity")
        #expect(bar.points == [PanelData.Bar.Point(id: 0, category: "Bath", value: 61.5, series: "humidity")])
        #expect(bar.series == ["humidity"])
    }

    @Test("bar without a text column labels bars by row number")
    func barRowNumbers() {
        let data = make(result([("v", .number)], [[1], [2]]), .bar(BarOptions()))
        guard case let .bar(bar) = data.content else {
            Issue.record("not a bar")
            return
        }
        #expect(bar.categoryColumn == nil)
        #expect(bar.points.map(\.category) == ["1", "2"])
    }

    // MARK: Line

    @Test("line over a datetime x: dates parsed, sorted, one series per numeric column")
    func lineDates() throws {
        let data = make(
            result([("at", .datetime), ("temp", .number), ("hum", .number)], [
                ["2026-10-31T10:00:00.000Z", 20, 50],
                ["2026-10-31T09:00:00Z", 19, nil],
                ["not a date", 1, 1],
            ]),
            .line(LineOptions())
        )
        guard case let .line(line) = data.content else {
            Issue.record("not a line")
            return
        }
        let nine = try #require(StoreTimestamp.date(from: "2026-10-31T09:00:00.000Z"))
        #expect(line.xColumn == "at")
        #expect(line.xKind == .date)
        #expect(line.series.map(\.name) == ["temp", "hum"])
        #expect(line.series[0].points == [
            .init(x: .date(nine), value: 19), .init(x: .date(nine.addingTimeInterval(3600)), value: 20),
        ])
        #expect(line.series[1].points.count == 1)
        #expect(line.series.allSatisfy { !$0.isBucketed })
    }

    @Test("line splits one value column by the remaining text column: one series per room")
    func lineGroups() {
        let data = make(
            result([("hour", .datetime), ("room", .text), ("humidity", .number)], [
                ["2026-10-31T09:00:00Z", "Bath", 60], ["2026-10-31T09:00:00Z", "Bed", 45],
                ["2026-10-31T10:00:00Z", "Bath", 62],
            ]),
            .line(LineOptions(x: "hour", series: ["humidity"]))
        )
        guard case let .line(line) = data.content else {
            Issue.record("not a line")
            return
        }
        #expect(line.series.map(\.name) == ["Bath", "Bed"])
        #expect(line.series.map(\.points.count) == [2, 1])
    }

    @Test("several value columns split by a group are named group · column")
    func lineGroupedColumns() {
        let data = make(
            result([("x", .number), ("room", .text), ("a", .number), ("b", .number)], [[1, "Bath", 1, 2]]),
            .line(LineOptions(x: "x"))
        )
        guard case let .line(line) = data.content else {
            Issue.record("not a line")
            return
        }
        #expect(line.xKind == .number)
        #expect(line.series.map(\.name) == ["Bath · a", "Bath · b"])
    }

    @Test("a text x keeps first-appearance order; no x at all uses row numbers")
    func lineTextAndRowX() {
        let text = make(
            result([("day", .text), ("v", .number)], [["Tue", 2], ["Mon", 1], ["Tue", 3]]),
            .line(LineOptions())
        )
        guard case let .line(line) = text.content else {
            Issue.record("not a line")
            return
        }
        #expect(line.xKind == .text)
        #expect(line.series[0].points.map(\.x) == [.text("Tue"), .text("Tue"), .text("Mon")])
        let rows = make(result([("v", .number)], [[5], [6]]), .line(LineOptions()))
        guard case let .line(rowLine) = rows.content else {
            Issue.record("not a line")
            return
        }
        #expect(rowLine.xColumn == nil)
        #expect(rowLine.series[0].points.map(\.x) == [.number(1), .number(2)])
    }

    @Test("a series longer than the cap is bucketed to 500 points")
    func lineBucketed() {
        let rows: [[JSONValue]] = (0 ..< 1000).map { [.number(Double($0)), .number(Double($0))] }
        let data = make(result([("x", .number), ("v", .number)], rows), .line(LineOptions(x: "x")))
        guard case let .line(line) = data.content else {
            Issue.record("not a line")
            return
        }
        #expect(line.series[0].isBucketed)
        #expect(line.series[0].points.count == ChartBucketer.maxPoints)
        #expect(line.series[0].points.first == .init(x: .number(0.5), value: 0.5))
        #expect(data.rowCount == 1000)
    }
}
