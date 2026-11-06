// TableValueList — the data behind a header menu's value checklist (D-106): what the menu asks for
// (`TableValueQuery`), what a source answers (`TableValueList`), and the in-memory source for section tables
// (`TableValueLister`). An open Data table answers from SQL (`UserTables.distinctValues`, or `BuiltInTable.distinctSQL`
// for Device events); a section table answers here over the same row-value function its filters use, so neither
// needs code of its own. Keys follow `RowFilter.values`: `nil` is "(Empty)" (NULL or empty text), a number in its
// shortest form, a boolean `true` / `false`, a date its local day. Pure and tested on macOS.

import FlowStore
import Foundation

/// What a header menu asks its value source for.
struct TableValueQuery: Sendable, Hashable {
    /// The column whose values are listed (`TableFilterColumn.id`).
    let column: String
    /// The menu's "Search values" text; empty lists every value.
    let search: String
    /// The table's filters on every other column, plus the condition staged in the menu for this column. The
    /// source adds the table's quick search itself (it knows its own search rule).
    let otherFilters: [RowFilter]
    /// The cap: at most this many values come back (200).
    let limit: Int

    init(column: String, search: String = "", otherFilters: [RowFilter] = [], limit: Int = RowListSQL.listLimit) {
        self.column = column
        self.search = search
        self.otherFilters = otherFilters
        self.limit = limit
    }
}

/// One checklist entry: a value key (`nil` = "(Empty)") and how many rows hold it.
struct TableValueItem: Sendable, Hashable {
    let value: String?
    let count: Int

    /// The key compared exactly (Unicode scalars), for sets and view identity.
    var key: TableValueKey {
        TableValueKey(value)
    }
}

/// A column's value list as a source answers it.
struct TableValueList: Sendable, Hashable {
    let items: [TableValueItem]
    /// How many distinct values match before the cap ("Showing 200 of N values").
    let distinctCount: Int
    let isCapped: Bool
    /// How many rows hold a listed value, for the "Select all" line; `nil` hides it (a list cell counts a row once
    /// per item, so a total would mislead).
    var rowCount: Int?
    /// Why the list could not be read, in product words; the menu shows it instead of the checklist.
    var failure: String?

    static let empty = TableValueList(items: [], distinctCount: 0, isCapped: false)

    init(
        items: [TableValueItem], distinctCount: Int, isCapped: Bool, rowCount: Int? = nil, failure: String? = nil
    ) {
        self.items = items
        self.distinctCount = distinctCount
        self.isCapped = isCapped
        self.rowCount = rowCount
        self.failure = failure
    }

    /// A FlowStore list (user tables, Device events).
    init(_ values: DistinctValues) {
        self.init(
            items: values.values.map { TableValueItem(value: $0.value, count: $0.count) },
            distinctCount: values.distinctCount, isCapped: values.isCapped, rowCount: values.rowCount
        )
    }

    /// A list that could not be read.
    static func failed(_ message: String) -> TableValueList {
        TableValueList(items: [], distinctCount: 0, isCapped: false, failure: message)
    }
}

/// The column's sort as the header menu shows it; `nil` (where a sort is asked for) means the column cannot sort.
enum TableHeaderSort: Sendable, Hashable {
    case none, ascending, descending
}

/// A section table's D-103 declarations: its filterable columns and one row's value for a column.
struct TableRowValues<Row> {
    let columns: [TableFilterColumn]
    let value: (Row, String) -> TableFilterValue
}

/// The in-memory value source of a section table.
enum TableValueLister {
    /// The distinct values of `column` over `rows` (already narrowed by the table's quick search and its own
    /// controls), under `query.otherFilters`, narrowed by `query.search`, in list order and capped at
    /// `query.limit`. A list cell counts once per item key (a device with two lights counts under "Brightness"
    /// once); its rows then carry no total. `table` holds the table's D-103 declarations. Days are local days in
    /// `timeZone`; the search finds a day by its key or by the label the checklist shows (`dayLabels`), as the SQL
    /// lists do.
    static func values<Row>(
        rows: [Row], column: TableFilterColumn, query: TableValueQuery, now: Date, table: TableRowValues<Row>,
        timeZone: TimeZone = .current, dayLabels: DayLabelFormat = TableValueLabel.days
    ) -> TableValueList {
        guard column.type != .json else { return .empty }
        let value = table.value
        let kept = TableFilterMatcher.filter(
            rows, by: query.otherFilters, columns: table.columns, now: now, timeZone: timeZone, value: value
        )
        // Keyed by Unicode scalars, as SQLite compares text: "Café" and "Cafe\u{301}" are two values there.
        var counts: [TableValueKey: Int] = [:]
        var isListCell = false
        for row in kept {
            let cell = value(row, column.id)
            if case .list = cell {
                isListCell = true
            } else if case .texts = cell {
                isListCell = true
            }
            for key in Set(cell.listKeys(type: column.type, timeZone: timeZone).map(TableValueKey.init)) {
                counts[key, default: 0] += 1
            }
        }
        let term = TableValueOrder.searchFolded(query.search.trimmingCharacters(in: .whitespaces))
        let matching = counts.keys.filter { key in
            guard !term.isEmpty else { return true }
            if TableValueOrder.contains(TableValueOrder.searchFolded(key.value ?? RowListSQL.emptyLabel), term) {
                return true
            }
            guard column.type == .datetime, let label = key.value.flatMap(dayLabels.label(forDayKey:)) else {
                return false
            }
            return TableValueOrder.contains(TableValueOrder.searchFolded(label), term)
        }
        let ordered = TableValueOrder.sorted(matching.map(\.value), type: column.type)
        let shown = ordered.prefix(max(1, query.limit)).map { key in
            TableValueItem(value: key, count: counts[TableValueKey(key)] ?? 0)
        }
        return TableValueList(
            items: Array(shown), distinctCount: ordered.count, isCapped: ordered.count > shown.count,
            rowCount: isListCell ? nil : matching.reduce(0) { $0 + (counts[$1] ?? 0) }
        )
    }
}

/// The list order of value keys, the same as FlowStore's SQL (`RowListSQL.distinctSQL`): text case-insensitively
/// (ASCII, as SQLite's `lower`) then exactly, numbers numerically, booleans false first, dates newest first;
/// "(Empty)" last.
enum TableValueOrder {
    static func sorted(_ keys: [String?], type: ColumnType) -> [String?] {
        keys.sorted { lhs, rhs in
            guard let lhs else { return false }
            guard let rhs else { return true }
            return before(lhs, rhs, type: type)
        }
    }

    private static func before(_ lhs: String, _ rhs: String, type: ColumnType) -> Bool {
        switch type {
        case .number:
            if let left = Double(lhs), let right = Double(rhs), left != right {
                return left < right
            }
            return scalars(lhs, rhs)
        case .datetime:
            return scalars(rhs, lhs)
        case .boolean:
            return lhs == "false" && rhs == "true"
        case .text, .json:
            let left = folded(lhs)
            let right = folded(rhs)
            if left != right {
                return left.lexicographicallyPrecedes(right)
            }
            return scalars(lhs, rhs)
        }
    }

    private static func scalars(_ lhs: String, _ rhs: String) -> Bool {
        lhs.unicodeScalars.map(\.value).lexicographicallyPrecedes(rhs.unicodeScalars.map(\.value))
    }

    /// The text with ASCII capitals lowered, as scalars (SQLite's `lower` and `LIKE` folding).
    static func folded(_ text: String) -> [UInt32] {
        text.unicodeScalars.map { scalar in
            (65 ... 90).contains(scalar.value) ? scalar.value + 32 : scalar.value
        }
    }

    /// The text as "Search values" compares it: Swift's `lowercased()` (Unicode, as FlowStore's `sereno_lower` and
    /// the quick search), as scalars, so "é" finds "É" and "École". Only the search folds this way; the order above
    /// keeps SQLite's ASCII-only `lower`.
    static func searchFolded(_ text: String) -> [UInt32] {
        text.lowercased().unicodeScalars.map(\.value)
    }

    static func contains(_ haystack: [UInt32], _ needle: [UInt32]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard needle.count <= haystack.count else { return false }
        return (0 ... haystack.count - needle.count).contains { start in
            haystack[start ..< start + needle.count].elementsEqual(needle)
        }
    }
}

/// How a value key reads in the checklist and on a chip.
enum TableValueLabel {
    /// The day labels of the user's locale, read once (the value search of the SQL lists uses the same format).
    static let days = DayLabelFormat.current

    /// The checklist's line: "(Empty)", a day as the locale writes it ("Fri, Nov 6, 2026"), anything else as its key.
    static func full(_ key: String?, type: ColumnType) -> String {
        guard let key else { return RowListSQL.emptyLabel }
        guard type == .datetime else { return key }
        return days.label(forDayKey: key) ?? key
    }

    /// The chip's form: a day as "6 Nov".
    static func short(_ key: String?, type: ColumnType) -> String {
        guard let key else { return RowListSQL.emptyLabel }
        guard type == .datetime, let date = day(key) else { return key }
        return date.formatted(Date.FormatStyle(timeZone: .gmt).day().month(.abbreviated))
    }

    private static func day(_ key: String) -> Date? {
        guard RowListSQL.isDayKey(key) else { return nil }
        return try? Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day().parse(key)
    }
}
