// PanelData — a panel's `QueryResult` shaped for its visualization (ADR 0031 §4): column roles, the stat value,
// bar pairs, line series capped by `ChartBucketer`, number formatting. Pure and UIKit-free; tested by swift test.

import FlowEngine
import FlowStore
import Foundation

public struct PanelData: Sendable, Equatable {
    /// Why a result cannot be drawn as the panel's visualization; shown in the card body (D-65).
    public enum Problem: Sendable, Hashable, CustomStringConvertible {
        case noRows
        case noNumericColumn
        /// The options name a column the result does not have (`x`, `y` or a series).
        case columnNotFound(String)

        public var description: String {
            switch self {
            case .noRows: "No rows"
            case .noNumericColumn: "No numeric column to plot"
            case let .columnNotFound(name): "Column “\(name)” not found"
            }
        }
    }

    public struct Stat: Sendable, Hashable {
        /// The formatted value: a number with the panel's decimals, text verbatim, `—` for NULL.
        public var text: String
        public var unit: String?
        /// The number behind `text`, when the cell is one.
        public var value: Double?
        public var column: String
    }

    public struct Table: Sendable, Hashable {
        public var columns: [QueryResult.Column]
        public var rows: [[JSONValue]]
    }

    public struct Bar: Sendable, Hashable {
        public struct Point: Sendable, Hashable, Identifiable {
            /// The row's position in the result, so repeated categories stay distinct.
            public var id: Int
            public var category: String
            public var value: Double
        }

        /// `nil` when the result has no text or date column: categories are then row numbers.
        public var categoryColumn: String?
        public var valueColumn: String
        public var points: [Point]
    }

    public enum XKind: Sendable, Hashable {
        case date
        case number
        case text
    }

    public enum XValue: Sendable, Hashable {
        case date(Date)
        case number(Double)
        case text(String)
    }

    public struct Line: Sendable, Hashable {
        public struct Point: Sendable, Hashable {
            public var x: XValue
            public var value: Double
        }

        public struct Series: Sendable, Hashable, Identifiable {
            public var name: String
            public var points: [Point]
            /// The series had more than ``ChartBucketer/maxPoints`` points and was averaged into buckets.
            public var isBucketed: Bool

            public var id: String {
                name
            }
        }

        /// `nil` when the result has no text or date column: x is then the row number.
        public var xColumn: String?
        public var xKind: XKind
        public var series: [Series]
    }

    public enum Content: Sendable, Hashable {
        case stat(Stat)
        case table(Table)
        case bar(Bar)
        case line(Line)
        case problem(Problem)
    }

    public var content: Content
    /// Rows in the result (at most the 1000-row cap).
    public var rowCount: Int

    public init(content: Content, rowCount: Int) {
        self.content = content
        self.rowCount = rowCount
    }

    public var problem: Problem? {
        if case let .problem(problem) = content {
            problem
        } else {
            nil
        }
    }

    /// Shapes `result` for `options`' visualization. Role inference: the x/category column is the one the options
    /// name, else the first text or datetime column; values are the numeric columns other than x (or the named
    /// ones). A line whose result also has a text column other than x splits its values by that column, so
    /// `hour, room, humidity` draws one line per room.
    public static func make(
        _ result: QueryResult, options: PanelOptions, locale: Locale = .autoupdatingCurrent
    ) -> PanelData {
        let content: Content = if result.rows.isEmpty {
            .problem(.noRows)
        } else {
            switch options {
            case let .stat(stat): .stat(makeStat(result, options: stat, locale: locale))
            case .table: .table(Table(columns: result.columns, rows: result.rows))
            case let .bar(bar): makeBar(result, options: bar)
            case let .line(line): makeLine(result, options: line)
            }
        }
        return PanelData(content: content, rowCount: result.rows.count)
    }

    // MARK: - Formatting

    /// `1,234.5` in `locale`: exactly `decimals` fraction digits when given (clamped to 0…10), else up to two.
    public static func format(_ value: Double, decimals: Int?, locale: Locale = .autoupdatingCurrent) -> String {
        let style = FloatingPointFormatStyle<Double>.number.locale(locale)
        if let decimals {
            return value.formatted(style.precision(.fractionLength(min(max(decimals, 0), 10))))
        }
        return value.formatted(style.precision(.fractionLength(0 ... 2)))
    }

    /// A cell as a category or label: text verbatim, numbers formatted, `—` for NULL.
    static func label(_ value: JSONValue, locale: Locale = .autoupdatingCurrent) -> String {
        switch value {
        case .null: "—"
        case let .string(text): text
        case let .number(number): format(number, decimals: nil, locale: locale)
        case .bool, .array, .object: value.description
        }
    }

    static func number(_ value: JSONValue) -> Double? {
        if case let .number(number) = value, number.isFinite {
            number
        } else {
            nil
        }
    }

    // MARK: - Roles

    private enum Role {
        case found(Int?)
        case missing(String)
    }

    /// The named column, or the first text/datetime column when no name is given (`nil` when there is none).
    private static func categoryColumn(named name: String?, in columns: [QueryResult.Column]) -> Role {
        if let name = name?.nilIfBlank {
            guard let index = columns.firstIndex(where: { $0.name == name }) else { return .missing(name) }
            return .found(index)
        }
        return .found(columns.firstIndex { $0.type == .text || $0.type == .datetime })
    }

    private static func isNumeric(_ column: QueryResult.Column) -> Bool {
        column.type == .number
    }

    // MARK: - Stat

    private static func makeStat(_ result: QueryResult, options: StatOptions, locale: Locale) -> Stat {
        let cell = result.rows[0].first ?? .null
        let column = result.columns.first?.name ?? ""
        let unit = options.unit?.nilIfBlank
        if let value = number(cell) {
            return Stat(
                text: format(value, decimals: options.decimals, locale: locale),
                unit: unit,
                value: value,
                column: column
            )
        }
        return Stat(text: label(cell, locale: locale), unit: cell.isNull ? nil : unit, value: nil, column: column)
    }

    // MARK: - Bar

    private static func makeBar(_ result: QueryResult, options: BarOptions) -> Content {
        let columns = result.columns
        let category: Int?
        switch categoryColumn(named: options.x, in: columns) {
        case let .missing(name): return .problem(.columnNotFound(name))
        case let .found(index): category = index
        }
        let valueIndex: Int
        if let name = options.y?.nilIfBlank {
            guard let index = columns.firstIndex(where: { $0.name == name }) else {
                return .problem(.columnNotFound(name))
            }
            guard isNumeric(columns[index]) else { return .problem(.noNumericColumn) }
            valueIndex = index
        } else {
            guard let index = columns.indices.first(where: { $0 != category && isNumeric(columns[$0]) }) else {
                return .problem(.noNumericColumn)
            }
            valueIndex = index
        }
        let points = result.rows.enumerated().compactMap { offset, row -> Bar.Point? in
            guard let value = row[safe: valueIndex].flatMap(number) else { return nil }
            let name = category.map { label(row[safe: $0] ?? .null) } ?? String(offset + 1)
            return Bar.Point(id: offset, category: name, value: value)
        }
        return .bar(Bar(
            categoryColumn: category.map { columns[$0].name }, valueColumn: columns[valueIndex].name, points: points
        ))
    }

    // MARK: - Line

    private static func makeLine(_ result: QueryResult, options: LineOptions) -> Content {
        let columns = result.columns
        let xIndex: Int?
        switch categoryColumn(named: options.x, in: columns) {
        case let .missing(name): return .problem(.columnNotFound(name))
        case let .found(index): xIndex = index
        }
        var values: [Int] = []
        let named = options.series.compactMap(\.nilIfBlank)
        if named.isEmpty {
            values = columns.indices.filter { $0 != xIndex && isNumeric(columns[$0]) }
        } else {
            for name in named {
                guard let index = columns.firstIndex(where: { $0.name == name }) else {
                    return .problem(.columnNotFound(name))
                }
                values.append(index)
            }
            values = values.filter { isNumeric(columns[$0]) }
        }
        guard !values.isEmpty else { return .problem(.noNumericColumn) }
        let group = columns.indices.first { $0 != xIndex && !values.contains($0) && columns[$0].type == .text }
        let kind: XKind = switch xIndex.map({ columns[$0].type }) {
        case .datetime: .date
        case .number, nil: .number
        default: .text
        }
        let rows = LineRows(result: result, xIndex: xIndex, kind: kind, values: values, group: group)
        return .line(Line(xColumn: xIndex.map { columns[$0].name }, xKind: kind, series: rows.series()))
    }
}

/// The rows of a line result grouped into named series, ordered by x and bucketed.
private struct LineRows {
    let result: QueryResult
    let xIndex: Int?
    let kind: PanelData.XKind
    let values: [Int]
    let group: Int?

    func series() -> [PanelData.Line.Series] {
        var order: [String] = []
        var points: [String: [ChartBucketer.Point]] = [:]
        var labels: [String] = []
        var ordinals: [String: Int] = [:]
        for (offset, row) in result.rows.enumerated() {
            guard let x = position(row, offset: offset, labels: &labels, ordinals: &ordinals) else { continue }
            let groupName = group.map { PanelData.label(row[safe: $0] ?? .null) }
            for index in values {
                guard let value = row[safe: index].flatMap(PanelData.number) else { continue }
                let column = result.columns[index].name
                let name = switch groupName {
                case let .some(groupName) where values.count == 1: groupName
                case let .some(groupName): "\(groupName) · \(column)"
                case .none: column
                }
                if points[name] == nil {
                    order.append(name)
                }
                points[name, default: []].append(ChartBucketer.Point(x: x, y: value))
            }
        }
        return order.map { name in
            let raw = points[name] ?? []
            let bucketed = ChartBucketer.bucket(raw)
            return PanelData.Line.Series(
                name: name,
                points: bucketed.map { PanelData.Line.Point(x: xValue($0.x, labels: labels), value: $0.y) },
                isBucketed: raw.count > ChartBucketer.maxPoints
            )
        }
    }

    /// x as a number the bucketer orders by: seconds since 1970, the number itself, or a text label's order of
    /// first appearance. `nil` skips the row (NULL or an unreadable date).
    private func position(
        _ row: [JSONValue], offset: Int, labels: inout [String], ordinals: inout [String: Int]
    ) -> Double? {
        guard let xIndex else { return Double(offset + 1) }
        let cell = row[safe: xIndex] ?? .null
        switch kind {
        case .date:
            guard case let .string(text) = cell, let stamp = TypeInference.timestamp(from: text),
                  let date = StoreTimestamp.date(from: stamp) else { return nil }
            return date.timeIntervalSince1970
        case .number:
            return PanelData.number(cell)
        case .text:
            guard !cell.isNull else { return nil }
            let label = PanelData.label(cell)
            if let ordinal = ordinals[label] {
                return Double(ordinal)
            }
            ordinals[label] = labels.count
            labels.append(label)
            return Double(labels.count - 1)
        }
    }

    private func xValue(_ position: Double, labels: [String]) -> PanelData.XValue {
        switch kind {
        case .date: .date(Date(timeIntervalSince1970: position))
        case .number: .number(position)
        case .text: .text(labels[min(max(Int(position.rounded()), 0), labels.count - 1)])
        }
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
