// DataGridResultSort — header-click sorting for rows the grid already holds: a query result in the Data tab and a
// dashboard table panel (D-102). A table page sorts in SQL (`GridState.toggleSort`); a result has no query to
// re-run, so its shown rows are ordered in memory. Click sorts ascending, the same header again descending; one key.
// Values compare by type: numbers (and booleans, false before true) numerically, text case-insensitively, JSON by its
// one-line text; NULL always last. Ties keep the result's own order. Pure and tested on macOS.

import FlowEngine
import Foundation

/// The one sort key of a result grid.
struct ResultSort: Sendable, Hashable {
    var column: String
    var ascending: Bool

    /// Click on `column`: ascending, or the other direction when it is already the key.
    static func toggled(_ current: ResultSort?, column: String) -> ResultSort {
        if let current, current.column == column {
            return ResultSort(column: column, ascending: !current.ascending)
        }
        return ResultSort(column: column, ascending: true)
    }

    /// The header's indicator for `column` (no order number: one key).
    func badge(for column: String) -> SortBadge? {
        column == self.column ? SortBadge(ascending: ascending, order: nil) : nil
    }
}

enum DataGridResultSort {
    /// The row indices of `rows` in display order: `0 ..< rows.count` when there is no key or the key's column is
    /// not in `columns`.
    static func order(_ rows: [[JSONValue]], columns: [String], by sort: ResultSort?) -> [Int] {
        let indices = Array(rows.indices)
        guard let sort, let column = columns.firstIndex(of: sort.column) else { return indices }
        let keys = rows.map { $0.indices.contains(column) ? $0[column] : .null }
        return indices.sorted { lhs, rhs in
            switch compare(keys[lhs], keys[rhs], ascending: sort.ascending) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: lhs < rhs
            }
        }
    }

    /// `lhs` against `rhs` in the sort's direction; NULL sorts after every value in both directions.
    static func compare(_ lhs: JSONValue, _ rhs: JSONValue, ascending: Bool) -> ComparisonResult {
        switch (lhs.isNull, rhs.isNull) {
        case (true, true): return .orderedSame
        case (true, false): return .orderedDescending
        case (false, true): return .orderedAscending
        case (false, false): break
        }
        let result = compareValues(lhs, rhs)
        guard !ascending else { return result }
        return switch result {
        case .orderedAscending: .orderedDescending
        case .orderedDescending: .orderedAscending
        case .orderedSame: .orderedSame
        }
    }

    /// Two non-null values, ascending: numbers before text before JSON when the kinds differ.
    private static func compareValues(_ lhs: JSONValue, _ rhs: JSONValue) -> ComparisonResult {
        let left = key(lhs)
        let right = key(rhs)
        if left.rank != right.rank {
            return left.rank < right.rank ? .orderedAscending : .orderedDescending
        }
        if let lhs = left.number, let rhs = right.number {
            return lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
        }
        return left.text.compare(right.text, options: [.caseInsensitive])
    }

    /// A value's place in the order: its kind's rank, then its number or its text.
    private struct Key {
        var rank: Int
        var number: Double?
        var text = ""
    }

    private static func key(_ value: JSONValue) -> Key {
        switch value {
        case let .number(number): Key(rank: 0, number: number)
        case let .bool(flag): Key(rank: 0, number: flag ? 1 : 0)
        case let .string(text): Key(rank: 1, text: text)
        case .null, .array, .object: Key(rank: 2, text: DataFormat.cellText(value))
        }
    }
}
