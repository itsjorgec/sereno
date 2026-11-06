// DataOverviewListing — the Data overview's rows and their order (DESIGN §10, D-75, D-102): built-in and user
// tables as one list, sorted together by the active column; Name ascending by default. Pure, so the rules are tested
// without a view; `DataModel.visibleSummaries` orders with the same function.

import FlowStore
import Foundation

/// One overview row: the summary plus the values its columns show and sort by (the `Table`'s key paths).
struct DataOverviewRow: Identifiable {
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

    var id: String {
        summary.name
    }

    init(_ summary: UserTableSummary, writers: [String: [String]], retention: [String: Int]) {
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
    }
}

enum DataOverviewListing {
    /// `builtIn` and `user` merged into one list ordered by `sort` (D-75).
    static func rows(
        builtIn: [UserTableSummary], user: [UserTableSummary], sort: RowSort, writers: [String: [String]],
        retention: [String: Int]
    ) -> [DataOverviewRow] {
        let column = OverviewColumn(rawValue: sort.column) ?? .name
        return (builtIn + user)
            .map { DataOverviewRow($0, writers: writers, retention: retention) }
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
