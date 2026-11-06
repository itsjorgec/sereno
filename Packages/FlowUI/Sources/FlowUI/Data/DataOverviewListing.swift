// DataOverviewListing — the Data overview's rows and their order (DESIGN §10, D-75, D-102): built-in and user
// tables as one list, narrowed by the Filter chips (D-103) and sorted together by the active column; Name ascending
// by default. Pure, so the rules are tested without a view; `DataModel.overviewRows` and `visibleSummaries` use it.

import FlowStore
import Foundation

/// One overview row: the summary plus the values its columns sort by and the text they show. A complete value
/// (`SectionGrid` skips a row while it is equal): the relative times are worked out at the listing's `now`, so a row
/// redraws when its text changes, not on every reload.
struct DataOverviewRow: Identifiable, Equatable {
    let summary: UserTableSummary
    /// What the Name column shows and sorts by: "Device events" for a built-in table, else the table name.
    let title: String
    let isBuiltIn: Bool
    let rowCount: Int
    /// The size in bytes; an unknown size sorts as 0.
    let sizeKey: Int64
    /// Never written sorts as the oldest.
    let lastWriteKey: Date
    /// Retention in days; Forever (and a built-in table, which shows "—") sorts after every number.
    let retentionKey: Int
    /// No creation time sorts as the oldest.
    let createdKey: Date
    /// The `flow/action` slugs of the Store actions writing the table.
    let writers: [String]
    /// The first writer; a table nobody writes sorts first when ascending.
    let writtenByKey: String
    /// The Retention column's text ("Forever", "30 days"); `nil` for a built-in table, which shows "—".
    let retentionText: String?
    /// The cells' text: "1,204", "48 KB", "2 min ago", "—".
    let rowsText: String
    let sizeText: String
    let lastWriteText: String
    let createdText: String
    let writtenByText: String

    var id: String {
        summary.name
    }

    init(
        _ summary: UserTableSummary, writers: [String: [String]], retention: [String: Int], now: Date = .distantPast
    ) {
        self.summary = summary
        title = BuiltInTable.title(of: summary.name)
        isBuiltIn = BuiltInTable.isBuiltIn(summary.name)
        rowCount = summary.info.rowCount
        sizeKey = summary.info.sizeBytes ?? 0
        lastWriteKey = summary.lastWriteAt ?? .distantPast
        retentionKey = retention[summary.name] ?? Int.max
        createdKey = summary.tableCreatedAt ?? .distantPast
        self.writers = writers[summary.name] ?? []
        writtenByKey = self.writers.first ?? ""
        retentionText = isBuiltIn ? nil : DataModel.retentionLabel(retention[summary.name])
        rowsText = DataFormat.count(summary.info.rowCount)
        sizeText = DataFormat.bytes(summary.info.sizeBytes)
        lastWriteText = DataFormat.relative(summary.lastWriteAt, now: now)
        createdText = DataFormat.relative(summary.tableCreatedAt, now: now)
        writtenByText = self.writers.isEmpty ? "—" : self.writers.joined(separator: ", ")
    }

    /// The Retention cell: "Forever", "30 days", or "—" for a built-in table.
    var retentionCellText: String {
        retentionText ?? "—"
    }
}

enum DataOverviewListing {
    /// `builtIn` and `user` merged into one list, narrowed by `filters` (matched at `now`, D-103) and ordered by
    /// `sort` (D-75).
    static func rows(
        builtIn: [UserTableSummary], user: [UserTableSummary], sort: RowSort, writers: [String: [String]],
        retention: [String: Int], filters: [RowFilter] = [], now: Date = .distantPast
    ) -> [DataOverviewRow] {
        let column = OverviewColumn(rawValue: sort.column) ?? .name
        let all = (builtIn + user).map { DataOverviewRow($0, writers: writers, retention: retention, now: now) }
        return TableFilterMatcher.filter(all, by: filters, columns: filterColumns, now: now, value: filterValue)
            .sorted { lhs, rhs in
                let result = compare(lhs, rhs, by: column)
                if result != .orderedSame {
                    return sort.ascending ? result == .orderedAscending : result == .orderedDescending
                }
                // Ties fall back to the shown name, ascending in both directions, then the table name.
                let title = lhs.title.localizedStandardCompare(rhs.title)
                return title == .orderedSame ? lhs.summary.name < rhs.summary.name : title == .orderedAscending
            }
    }

    /// The Filter editor's columns, as the headers read, plus Built-in. Size is in bytes, as SQL keeps it; the
    /// value field says so.
    static let filterColumns: [TableFilterColumn] = [
        TableFilterColumn(id: OverviewColumn.name.rawValue, title: "Name", type: .text),
        TableFilterColumn(id: OverviewColumn.rows.rawValue, title: "Rows", type: .number),
        TableFilterColumn(
            id: OverviewColumn.size.rawValue, title: "Size", type: .number, placeholder: "bytes, e.g. 1048576"
        ),
        TableFilterColumn(id: OverviewColumn.lastWrite.rawValue, title: "Last write", type: .datetime),
        TableFilterColumn(id: OverviewColumn.retention.rawValue, title: "Retention", type: .text),
        TableFilterColumn(id: OverviewColumn.created.rawValue, title: "Created", type: .datetime),
        TableFilterColumn(id: OverviewColumn.writtenBy.rawValue, title: "Written by", type: .text),
        TableFilterColumn(id: builtInColumn, title: "Built-in", type: .boolean),
    ]

    /// The Built-in filter column's id (not a header: the pill after a built-in table's name).
    static let builtInColumn = "builtIn"

    /// `row`'s value for a filter column, as the table shows it; "—" (unknown, never, none) is empty.
    static func filterValue(of row: DataOverviewRow, column: String) -> TableFilterValue {
        if column == builtInColumn {
            return .boolean(row.isBuiltIn)
        }
        return switch OverviewColumn(rawValue: column) {
        case .name: .text(row.title)
        case .rows: .number(Double(row.rowCount))
        case .size: row.summary.info.sizeBytes.map { .number(Double($0)) } ?? .none
        case .lastWrite: .date(row.summary.lastWriteAt)
        case .retention: .text(row.retentionText)
        case .created: .date(row.summary.tableCreatedAt)
        // A list cell (D-106): a condition reads the cell's text, the value checklist ticks writer by writer.
        case .writtenBy: row.writers.isEmpty ? .none
            : .list(texts: [row.writers.joined(separator: ", ")], keys: row.writers)
        case nil: .none
        }
    }

    // MARK: Header menus (D-106)

    /// The user tables the overview search leaves: the term (trimmed, case-insensitive) in the name or a writer.
    static func searched(
        _ summaries: [UserTableSummary], writers: [String: [String]], search: String
    ) -> [UserTableSummary] {
        let term = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !term.isEmpty else { return summaries }
        return summaries.filter { summary in
            summary.name.lowercased().contains(term)
                || (writers[summary.name] ?? []).contains { $0.lowercased().contains(term) }
        }
    }

    /// A header menu's value list over `rows` (already searched, not filtered), under the query's other filters,
    /// worked out off the main actor.
    static func values(_ rows: [DataOverviewRow], query: TableValueQuery, now: Date) async -> TableValueList {
        await SectionTableHeaderMenu.values(
            rows, query: query, now: now, columns: filterColumns, value: { filterValue(of: $0, column: $1) }
        )
    }

    /// The Name column orders by the shown title (case-insensitive, numbers in order); the rest by value.
    static func compare(_ lhs: DataOverviewRow, _ rhs: DataOverviewRow, by column: OverviewColumn) -> ComparisonResult {
        func order<T: Comparable>(_ left: T, _ right: T) -> ComparisonResult {
            left == right ? .orderedSame : left < right ? .orderedAscending : .orderedDescending
        }
        return switch column {
        case .name: lhs.title.localizedStandardCompare(rhs.title)
        case .rows: order(lhs.rowCount, rhs.rowCount)
        case .size: order(lhs.sizeKey, rhs.sizeKey)
        case .lastWrite: order(lhs.lastWriteKey, rhs.lastWriteKey)
        case .retention: order(lhs.retentionKey, rhs.retentionKey)
        case .created: order(lhs.createdKey, rhs.createdKey)
        case .writtenBy: order(lhs.writtenByKey, rhs.writtenByKey)
        }
    }
}
