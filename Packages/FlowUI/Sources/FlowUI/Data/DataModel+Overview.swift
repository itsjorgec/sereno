// DataModel+Overview — the Data overview's header menus (D-106): the value list a column's menu (or the Filter
// editor's checklist) shows, Apply replacing that column's filters, and a menu's sort row.

import FlowStore
import Foundation

extension DataModel {
    /// The overview's value list for `query.column`: over the built-in and user tables the overview search leaves,
    /// under the query's other filters, worked out off the main actor.
    func overviewValues(_ query: TableValueQuery) async -> TableValueList {
        let now = now()
        let rows = DataOverviewListing.rows(
            builtIn: visibleBuiltInSummaries,
            user: DataOverviewListing.searched(summaries, writers: writers, search: overviewSearch),
            sort: overviewSort, writers: writers, retention: retentionByTable, now: now
        )
        return await DataOverviewListing.values(rows, query: query, now: now)
    }

    /// A header menu's Apply: `replacements` replace every overview filter on `column` (the chips show the result).
    func replaceOverviewFilters(on column: String, with replacements: [RowFilter]) {
        overviewFilters = SectionTableHeaderMenu.replacing(overviewFilters, on: column, with: replacements)
    }

    /// A header menu's sort row: that column, that direction (the same sort a header click sets).
    func sortOverview(by column: OverviewColumn, ascending: Bool) {
        let sort = RowSort(column: column.rawValue, ascending: ascending)
        if sort != overviewSort {
            overviewSort = sort
        }
    }
}
