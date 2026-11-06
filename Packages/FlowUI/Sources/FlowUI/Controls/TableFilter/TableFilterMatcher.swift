// TableFilterMatcher — the in-memory half of the shared table filters (D-103). Section tables hold their rows in
// memory, so their filters run here; an open Data table's run in SQL (FlowStore `UserTables.condition`). The two
// must agree, so every rule below restates the SQL one, and `TableFilterMatcherParityTests` runs the same filters
// through both:
//
// - text `is` / `is not` compare exactly, case and all (SQLite `=` with the BINARY collation, so Unicode scalars,
//   not Swift's canonical equivalence); `is not` also keeps empty cells (`col IS NULL OR col <> ?`).
// - `contains` / `starts with` are SQLite `LIKE`: case-insensitive for ASCII letters only (Ä and ä differ), and an
//   empty value matches every cell that is not NULL.
// - `is empty` is NULL or ""; `is not empty` is neither.
// - numbers: the value is trimmed of spaces and must be a finite number; NULL never matches (not even `≠`);
//   `between` is inclusive and takes its two ends in either order.
// - booleans: NULL is neither true nor false.
// - dates: a value is a date as `TypeInference.timestamp(from:)` reads it (ISO-8601, or `yyyy-MM-dd` = midnight UTC);
//   cells and bounds compare at the store's millisecond precision (`StoreTimestamp.normalized`); `before` / `after`
//   are strict, `between` inclusive in either order; "last 24 h" / "last 7 d" are `>= now - span` with no upper
//   bound, so a future date matches, as in SQL.
// - a filter whose value cannot be read, on an unknown column or with an operator its type does not offer, matches
//   nothing (SQL refuses the query instead; a section table has no query to refuse). The editor refuses such a
//   value before it becomes a filter (`problem(with:column:)`).

import FlowStore
import Foundation

enum TableFilterMatcher {
    /// Whether `value` (one row's value for the filter's column, of type `type`) satisfies `filter` at `now`.
    static func matches(_ filter: RowFilter, type: ColumnType, value: TableFilterValue, now: Date) -> Bool {
        guard RowFilter.Operator.operators(for: type).contains(filter.op) else { return false }
        switch type {
        case .text: return text(filter, value)
        case .number: return number(filter, value)
        case .boolean: return boolean(filter, value)
        case .datetime: return date(filter, value, now: now)
        case .json: return false
        }
    }

    /// Whether a row passes every filter (ANDed). `value` gives the row's value for a column id.
    static func matchesAll(
        _ filters: [RowFilter], columns: [TableFilterColumn], now: Date, value: (String) -> TableFilterValue
    ) -> Bool {
        filters.allSatisfy { filter in
            guard let column = columns.first(where: { $0.id == filter.column }) else { return false }
            return matches(filter, type: column.type, value: value(column.id), now: now)
        }
    }

    /// `rows` that pass every filter, in their order.
    static func filter<Row>(
        _ rows: [Row], by filters: [RowFilter], columns: [TableFilterColumn], now: Date,
        value: (Row, String) -> TableFilterValue
    ) -> [Row] {
        guard !filters.isEmpty else { return rows }
        return rows.filter { row in
            matchesAll(filters, columns: columns, now: now) { value(row, $0) }
        }
    }

    /// Why the editor cannot apply `filter` on `column`, in FlowStore's words ("“abc” is not a number (filter on
    /// Rows)."), or `nil` when it can. Text and boolean filters always can.
    static func problem(with filter: RowFilter, column: TableFilterColumn) -> String? {
        let values = [filter.value, filter.secondValue].prefix(filter.op.valueCount)
        for value in values {
            switch column.type {
            case .number where number(value) == nil:
                return RowQueryError.invalidValue(column: column.title, value: value, expected: "a number").description
            case .datetime where date(value) == nil:
                return RowQueryError.invalidValue(
                    column: column.title, value: value, expected: "a date (2026-09-30 or ISO-8601)"
                ).description
            default: continue
            }
        }
        return nil
    }

    // MARK: Values as the SQL builder reads them

    /// `UserTables.number`: trimmed of spaces, finite.
    static func number(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)), value.isFinite else { return nil }
        return value
    }

    /// `UserTables.timestamp`: the store's text for the date, read back at its precision.
    static func date(_ text: String) -> Date? {
        TypeInference.timestamp(from: text).flatMap(StoreTimestamp.date(from:))
    }

    // MARK: Text

    private static func text(_ filter: RowFilter, _ value: TableFilterValue) -> Bool {
        let cells: [String] = switch value {
        case let .text(text): [text]
        case let .texts(texts): texts
        default: []
        }
        switch filter.op {
        case .notEquals:
            return !cells.contains { same($0, filter.value) }
        case .isEmpty:
            return !cells.contains { !$0.isEmpty }
        default:
            return cells.contains { textCell($0, filter) }
        }
    }

    /// The positive text operators on one non-NULL cell.
    private static func textCell(_ cell: String, _ filter: RowFilter) -> Bool {
        switch filter.op {
        case .equals: same(cell, filter.value)
        case .contains: like(cell, filter.value, prefixOnly: false)
        case .startsWith: like(cell, filter.value, prefixOnly: true)
        case .isNotEmpty: !cell.isEmpty
        default: false
        }
    }

    /// SQLite `=` under BINARY: the same Unicode scalars.
    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.unicodeScalars.elementsEqual(rhs.unicodeScalars)
    }

    /// SQLite `LIKE '%value%'` / `LIKE 'value%'` with the value escaped: ASCII letters fold, nothing else does.
    private static func like(_ cell: String, _ value: String, prefixOnly: Bool) -> Bool {
        let haystack = folded(cell)
        let needle = folded(value)
        guard !needle.isEmpty else { return true }
        guard needle.count <= haystack.count else { return false }
        if prefixOnly {
            return haystack.starts(with: needle)
        }
        return (0 ... haystack.count - needle.count).contains { start in
            haystack[start ..< start + needle.count].elementsEqual(needle)
        }
    }

    private static func folded(_ text: String) -> [UInt32] {
        text.unicodeScalars.map { scalar in
            (65 ... 90).contains(scalar.value) ? scalar.value + 32 : scalar.value
        }
    }

    // MARK: Number, boolean, date

    private static func number(_ filter: RowFilter, _ value: TableFilterValue) -> Bool {
        guard case let .number(cell) = value, let bound = number(filter.value) else { return false }
        switch filter.op {
        case .eq: return cell == bound
        case .ne: return cell != bound
        case .gt: return cell > bound
        case .ge: return cell >= bound
        case .lt: return cell < bound
        case .le: return cell <= bound
        case .between:
            guard let other = number(filter.secondValue) else { return false }
            return min(bound, other) ... max(bound, other) ~= cell
        default: return false
        }
    }

    private static func boolean(_ filter: RowFilter, _ value: TableFilterValue) -> Bool {
        guard case let .boolean(cell) = value else { return false }
        return filter.op == .isTrue ? cell : !cell
    }

    private static func date(_ filter: RowFilter, _ value: TableFilterValue, now: Date) -> Bool {
        guard case let .date(raw) = value else { return false }
        let cell = StoreTimestamp.normalized(raw)
        switch filter.op {
        case .last24Hours, .last7Days:
            let span: TimeInterval = filter.op == .last24Hours ? 86400 : 7 * 86400
            return cell >= StoreTimestamp.normalized(now.addingTimeInterval(-span))
        case .between:
            guard let first = date(filter.value), let second = date(filter.secondValue) else { return false }
            return min(first, second) ... max(first, second) ~= cell
        case .before:
            guard let bound = date(filter.value) else { return false }
            return cell < bound
        case .after:
            guard let bound = date(filter.value) else { return false }
            return cell > bound
        default:
            return false
        }
    }
}
