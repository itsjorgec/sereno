// CredentialTableListingTests — the Credentials table's order and its header sort mapping (D-102, D-106).

import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Credentials table sort")
struct CredentialTableListingTests {
    private static func item(
        _ name: String, _ kind: CredentialKind, created: TimeInterval?, used: TimeInterval?, uses: Int
    ) -> CredentialItem {
        CredentialItem(
            name: name, kind: kind, createdAt: created.map(Date.init(timeIntervalSince1970:)),
            lastUsedAt: used.map(Date.init(timeIntervalSince1970:)), note: nil, hasMetadata: created != nil,
            uses: (0 ..< uses).map { CredentialUse(flowSlug: "flow", actionSlug: "action_\($0)") }
        )
    }

    /// `owm_key` and `zeta` tie on Kind, Created and Referenced by; `alpha` was never used and has no row.
    private let items = [
        item("zeta", .apiKey, created: 200, used: 300, uses: 1),
        item("alpha", .custom, created: nil, used: nil, uses: 0),
        item("owm_key", .apiKey, created: 200, used: 100, uses: 1),
        item("Bearer2", .bearer, created: 100, used: 50, uses: 3),
        item("bearer10", .bearer, created: 300, used: 400, uses: 2),
    ]

    private func names(_ column: CredentialSortColumn, ascending: Bool) -> [String] {
        CredentialTableListing.sorted(items, by: CredentialSort(column: column, ascending: ascending)).map(\.name)
    }

    @Test("the default sort is Name ascending")
    func defaultSort() {
        #expect(CredentialSort() == CredentialSort(column: .name, ascending: true))
    }

    @Test("Name: case-insensitive, numbers in order, both directions")
    func name() {
        #expect(names(.name, ascending: true) == ["alpha", "Bearer2", "bearer10", "owm_key", "zeta"])
        #expect(names(.name, ascending: false) == ["zeta", "owm_key", "bearer10", "Bearer2", "alpha"])
    }

    @Test("Kind sorts by the shown label; ties by name in both directions")
    func kind() {
        // "API key" < "Bearer token" < "Custom".
        #expect(names(.kind, ascending: true) == ["owm_key", "zeta", "Bearer2", "bearer10", "alpha"])
        #expect(names(.kind, ascending: false) == ["alpha", "Bearer2", "bearer10", "owm_key", "zeta"])
    }

    @Test("Created: no date sorts as the oldest; ties by name")
    func created() {
        #expect(names(.created, ascending: true) == ["alpha", "Bearer2", "owm_key", "zeta", "bearer10"])
        #expect(names(.created, ascending: false) == ["bearer10", "owm_key", "zeta", "Bearer2", "alpha"])
    }

    @Test("Last used: never is the oldest, first ascending and last descending")
    func lastUsed() {
        #expect(names(.lastUsed, ascending: true) == ["alpha", "Bearer2", "owm_key", "zeta", "bearer10"])
        #expect(names(.lastUsed, ascending: false) == ["bearer10", "zeta", "owm_key", "Bearer2", "alpha"])
    }

    @Test("Referenced by sorts by the use count; ties by name")
    func referencedBy() {
        #expect(names(.referencedBy, ascending: true) == ["alpha", "owm_key", "zeta", "bearer10", "Bearer2"])
        #expect(names(.referencedBy, ascending: false) == ["Bearer2", "bearer10", "owm_key", "zeta", "alpha"])
    }

    @Test("every column maps to its grid sort and back, in both directions; the id is the filter column's")
    func gridSortMapping() {
        for column in CredentialSortColumn.allCases {
            for ascending in [true, false] {
                let sort = CredentialSort(column: column, ascending: ascending)
                #expect(sort.grid == SectionGridSort(column: column.rawValue, ascending: ascending))
                #expect(CredentialSort(grid: sort.grid) == sort)
                #expect(CredentialTableListing.filterColumns.contains { $0.id == sort.grid.column })
            }
        }
        #expect(CredentialSort(grid: SectionGridSort(column: "note")) == nil)
    }
}
