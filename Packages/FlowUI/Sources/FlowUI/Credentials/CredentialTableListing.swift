// CredentialTableListing — the Credentials table's order (D-102): every column sorts, Name ascending by default; and
// its Filter chips (D-103): every column filters. Pure, so the rules are tested without a view. Rows carry names and
// metadata only, never a secret (ADR 0019): no filter column and no search can see a value.

import FlowStore
import Foundation

/// The Credentials table's sortable columns, in display order.
public enum CredentialSortColumn: String, CaseIterable, Sendable, Hashable {
    case name
    case kind
    case created
    case lastUsed
    case referencedBy
}

/// The Credentials table's sort: one column and a direction.
public struct CredentialSort: Sendable, Hashable {
    public var column: CredentialSortColumn
    public var ascending: Bool

    public init(column: CredentialSortColumn = .name, ascending: Bool = true) {
        self.column = column
        self.ascending = ascending
    }
}

extension CredentialSort {
    /// The sort as `SectionGrid`'s header binds it: the column id is the raw value (also the filter column id).
    var grid: SectionGridSort {
        SectionGridSort(column: column.rawValue, ascending: ascending)
    }

    /// The sort a header click asks for; `nil` for a column id the table does not have.
    init?(grid: SectionGridSort) {
        guard let column = CredentialSortColumn(rawValue: grid.column) else { return nil }
        self.init(column: column, ascending: grid.ascending)
    }
}

/// The values the table's columns sort by.
extension CredentialItem {
    /// The Kind column as shown ("API key", "Bearer token", …).
    var kindLabel: String {
        CredentialsFormat.kindLabel(kind)
    }

    /// A secret with no metadata row has no creation date and sorts as the oldest.
    var createdKey: Date {
        createdAt ?? .distantPast
    }

    /// "never" sorts as older than any use: first when ascending (least recently used first), last when descending.
    var lastUsedKey: Date {
        lastUsedAt ?? .distantPast
    }
}

enum CredentialTableListing {
    /// The Filter editor's columns, as the headers read. Never the secret: there is no such column (ADR 0019).
    static let filterColumns: [TableFilterColumn] = [
        TableFilterColumn(id: CredentialSortColumn.name.rawValue, title: "Name", type: .text),
        TableFilterColumn(id: CredentialSortColumn.kind.rawValue, title: "Kind", type: .text),
        TableFilterColumn(id: CredentialSortColumn.created.rawValue, title: "Created", type: .datetime),
        TableFilterColumn(id: CredentialSortColumn.lastUsed.rawValue, title: "Last used", type: .datetime),
        TableFilterColumn(id: CredentialSortColumn.referencedBy.rawValue, title: "Referenced by", type: .number),
    ]

    /// `item`'s value for a filter column: Kind by its label; no creation date and "never" used are empty.
    static func filterValue(of item: CredentialItem, column: String) -> TableFilterValue {
        switch CredentialSortColumn(rawValue: column) {
        case .name: .text(item.name)
        case .kind: .text(item.kindLabel)
        case .created: .date(item.createdAt)
        case .lastUsed: .date(item.lastUsedAt)
        case .referencedBy: .number(Double(item.useCount))
        case nil: .none
        }
    }

    /// `items` the toolbar search leaves: the term (trimmed, lowercased) in the name or the note. Never a secret.
    static func searched(_ items: [CredentialItem], for search: String) -> [CredentialItem] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return items }
        return items.filter { $0.name.contains(query) || ($0.note?.lowercased().contains(query) ?? false) }
    }

    /// A header menu's value list over `items` (already searched), under the query's other filters, worked out off
    /// the main actor (D-106). Its entries come from `filterValue(of:column:)`: names, kinds, dates, use counts.
    static func values(_ items: [CredentialItem], query: TableValueQuery, now: Date) async -> TableValueList {
        await SectionTableHeaderMenu.values(
            items, query: query, now: now, columns: filterColumns, value: { filterValue(of: $0, column: $1) }
        )
    }

    /// `items` that pass every filter (D-103), matched at `now`, in their order.
    static func filtered(_ items: [CredentialItem], by filters: [RowFilter], now: Date) -> [CredentialItem] {
        TableFilterMatcher.filter(items, by: filters, columns: filterColumns, now: now, value: filterValue(of:column:))
    }

    /// `items` ordered by `sort`; ties fall back to the name, ascending in both directions, so the order is stable.
    static func sorted(_ items: [CredentialItem], by sort: CredentialSort) -> [CredentialItem] {
        items.sorted { lhs, rhs in
            let result = compare(lhs, rhs, by: sort.column)
            if result != .orderedSame {
                return sort.ascending ? result == .orderedAscending : result == .orderedDescending
            }
            let name = lhs.name.localizedStandardCompare(rhs.name)
            return name == .orderedSame ? lhs.name < rhs.name : name == .orderedAscending
        }
    }

    /// Name and Kind compare as text (case-insensitive, numbers in order); the dates and the use count as values.
    static func compare(
        _ lhs: CredentialItem, _ rhs: CredentialItem, by column: CredentialSortColumn
    ) -> ComparisonResult {
        switch column {
        case .name: lhs.name.localizedStandardCompare(rhs.name)
        case .kind: lhs.kindLabel.localizedStandardCompare(rhs.kindLabel)
        case .created: lhs.createdKey.compare(rhs.createdKey)
        case .lastUsed: lhs.lastUsedKey.compare(rhs.lastUsedKey)
        case .referencedBy:
            lhs.useCount == rhs.useCount ? .orderedSame
                : lhs.useCount < rhs.useCount ? .orderedAscending : .orderedDescending
        }
    }
}
