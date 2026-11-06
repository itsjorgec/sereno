// SectionTableHeaderMenu — the Excel-style header menu (D-106) as the four section tables put it in `SectionGrid`'s
// `headerAccessory`: the shared `TableHeaderMenuButton` over the section's D-103 filter columns, its sort, its filters
// and an in-memory value list. The rules every section shares are pure and here: Apply replaces only that column's
// filters (where the first one stood, as the Data table does), and the value list is worked out off the main actor
// over the rows the quick search (and the section's own toolbar controls) left, under the other columns' filters.
//
// A section keeps one `TableHeaderMenuCenter` in its model, puts `.tableHeaderMenuHost(center)` on a view enclosing
// the grid, passes `values:` and `reopen:` to its `SectionTableFilters`, and closes the menu when a row opens, a sheet
// comes up or the section goes (the host closes it when it disappears).

import FlowStore
import SwiftUI

enum SectionTableHeaderMenu {
    /// `filters` with every filter on `column` replaced by `replacements`, placed where the column's first filter
    /// stood (at the end when it had none); the other columns' filters keep their order.
    static func replacing(_ filters: [RowFilter], on column: String, with replacements: [RowFilter]) -> [RowFilter] {
        var result = filters
        let at = result.firstIndex { $0.column == column }
        result.removeAll { $0.column == column }
        result.insert(contentsOf: replacements, at: min(at ?? result.count, result.count))
        return result
    }

    /// The header menu's view of a sort: `.none` when `column` is not the sorted one.
    static func sort(column: String, sortedColumn: String, ascending: Bool) -> TableHeaderSort {
        guard column == sortedColumn else { return .none }
        return ascending ? .ascending : .descending
    }

    /// The value list of `query.column` over `rows` (already narrowed by the quick search and the section's toolbar),
    /// worked out off the main actor; an unknown column lists nothing.
    @concurrent
    static func values<Row: Sendable>(
        _ rows: [Row], query: TableValueQuery, now: Date, columns: [TableFilterColumn],
        value: @escaping @Sendable (Row, String) -> TableFilterValue
    ) async -> TableValueList {
        list(rows, query: query, now: now, columns: columns, value: value)
    }

    /// `values(_:query:now:columns:value:)` on the caller's actor (tests).
    static func list<Row>(
        _ rows: [Row], query: TableValueQuery, now: Date, columns: [TableFilterColumn],
        value: @escaping (Row, String) -> TableFilterValue
    ) -> TableValueList {
        guard let column = columns.first(where: { $0.id == query.column }) else { return .empty }
        return TableValueLister.values(
            rows: rows, column: column, query: query, now: now, table: TableRowValues(columns: columns, value: value)
        )
    }
}
