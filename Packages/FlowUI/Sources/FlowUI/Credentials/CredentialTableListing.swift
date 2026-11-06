// CredentialTableListing — the Credentials table's order (D-102): every column sorts, Name ascending by default.
// Pure, so the rules are tested without a view. Rows carry names and metadata only, never a secret (ADR 0019).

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

/// The values the table's columns sort by (the `Table`'s key paths).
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
