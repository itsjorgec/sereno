// DataOverviewListingTests — the Data overview's order and its header mapping (D-75, D-102).

import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Data overview sort")
struct DataOverviewListingTests {
    private static func table(
        _ name: String, rows: Int, size: Int64?, written: TimeInterval?, created: TimeInterval?
    ) -> UserTableSummary {
        UserTableSummary(
            info: UserTableInfo(
                name: name, rowCount: rows, declaredColumns: [], sizeBytes: size,
                createdAt: created.map(Date.init(timeIntervalSince1970:))
            ),
            createdAt: nil, lastWriteAt: written.map(Date.init(timeIntervalSince1970:))
        )
    }

    /// A built-in row ("Device events") with user tables on both sides of it in every column.
    private let builtIn = [table(BuiltInTable.deviceEvents, rows: 50, size: 500, written: 50, created: 50)]
    private let user = [
        table("zulu", rows: 10, size: 100, written: 100, created: 10),
        table("alpha", rows: 100, size: nil, written: nil, created: nil),
        table("mid", rows: 10, size: 1000, written: 10, created: 100),
    ]
    private let writers = ["zulu": ["b_flow/store"], "mid": ["a_flow/store"]]
    private let retention = ["zulu": 30, "mid": 7]

    private func names(_ column: OverviewColumn, ascending: Bool) -> [String] {
        DataOverviewListing.rows(
            builtIn: builtIn, user: user, sort: RowSort(column: column.rawValue, ascending: ascending),
            writers: writers, retention: retention
        ).map(\.summary.name)
    }

    private let events = BuiltInTable.deviceEvents

    @Test("Name orders by the shown title, built-in rows among user tables")
    func name() {
        #expect(names(.name, ascending: true) == ["alpha", events, "mid", "zulu"])
        #expect(names(.name, ascending: false) == ["zulu", "mid", events, "alpha"])
    }

    @Test("Rows: ties by name in both directions")
    func rows() {
        #expect(names(.rows, ascending: true) == ["mid", "zulu", events, "alpha"])
        #expect(names(.rows, ascending: false) == ["alpha", events, "mid", "zulu"])
    }

    @Test("Size: an unknown size sorts as zero")
    func size() {
        #expect(names(.size, ascending: true) == ["alpha", "zulu", events, "mid"])
        #expect(names(.size, ascending: false) == ["mid", events, "zulu", "alpha"])
    }

    @Test("Last write: never written is the oldest")
    func lastWrite() {
        #expect(names(.lastWrite, ascending: true) == ["alpha", "mid", events, "zulu"])
        #expect(names(.lastWrite, ascending: false) == ["zulu", events, "mid", "alpha"])
    }

    @Test("Retention: Forever and built-in sort after every number; ties by name")
    func retentionColumn() {
        #expect(names(.retention, ascending: true) == ["mid", "zulu", "alpha", events])
        #expect(names(.retention, ascending: false) == ["alpha", events, "zulu", "mid"])
    }

    @Test("Created: no creation time is the oldest")
    func created() {
        #expect(names(.created, ascending: true) == ["alpha", "zulu", events, "mid"])
        #expect(names(.created, ascending: false) == ["mid", events, "zulu", "alpha"])
    }

    @Test("Written by: by the first writer; unwritten tables first ascending, ties by name")
    func writtenBy() {
        #expect(names(.writtenBy, ascending: true) == ["alpha", events, "mid", "zulu"])
        #expect(names(.writtenBy, ascending: false) == ["zulu", "mid", "alpha", events])
    }

    @Test("the model's user rows use the same order")
    func modelUsesListing() {
        let rows = DataOverviewListing.rows(
            builtIn: [], user: user, sort: RowSort(column: OverviewColumn.rows.rawValue), writers: [:], retention: [:]
        )
        #expect(rows.map(\.summary.name) == ["mid", "zulu", "alpha"])
        #expect(rows.allSatisfy { !$0.isBuiltIn })
    }

    @Test("every column id maps to the model's sort and its filter column and back, in both directions")
    @MainActor func gridSortMapping() {
        for column in OverviewColumn.allCases {
            for ascending in [true, false] {
                let sort = RowSort(column: column.rawValue, ascending: ascending)
                let grid = DataOverviewGrid.gridSort(sort)
                #expect(grid == SectionGridSort(column: column.rawValue, ascending: ascending))
                #expect(DataOverviewGrid.rowSort(grid) == sort)
            }
            #expect(DataOverviewGrid.filterColumn(for: column.rawValue)?.title == column.title)
        }
        // Built-in filters but has no header; an unknown id sorts nothing and shows as Name.
        #expect(DataOverviewGrid.rowSort(SectionGridSort(column: DataOverviewListing.builtInColumn)) == nil)
        #expect(DataOverviewGrid.gridSort(RowSort(column: "nope", ascending: false)).column == "name")
        #expect(DataOverviewGrid.columns.map(\.id) == OverviewColumn.allCases.map(\.rawValue))
        #expect(DataOverviewGrid.columns.map(\.title) == OverviewColumn.allCases.map(\.title))
        let numeric = DataOverviewGrid.columns.filter { $0.alignment == .numeric }.map(\.id)
        #expect(numeric == [OverviewColumn.rows.rawValue, OverviewColumn.size.rawValue])
    }

    @Test("a row is a complete value: its cell text, built-in rows sorted among user tables by every column")
    func rowValues() {
        let now = Date(timeIntervalSince1970: 100 + 120)
        let rows = DataOverviewListing.rows(
            builtIn: builtIn, user: user, sort: RowSort(column: OverviewColumn.name.rawValue), writers: writers,
            retention: retention, now: now
        )
        let events = rows.first { $0.isBuiltIn }
        let zulu = rows.first { $0.id == "zulu" }
        #expect(events?.retentionCellText == "—")
        #expect(zulu?.retentionCellText == "30 days")
        #expect(zulu?.writtenByText == "b_flow/store")
        #expect(rows.first { $0.id == "alpha" }?.writtenByText == "—")
        #expect(rows.first { $0.id == "alpha" }?.sizeText == "—")
        #expect(zulu?.lastWriteText == DataFormat.relative(Date(timeIntervalSince1970: 100), now: now))
        #expect(zulu?.rowsText == DataFormat.count(10))
        // Equal inputs give equal rows; a later clock changes only the relative text.
        let again = DataOverviewListing.rows(
            builtIn: builtIn, user: user, sort: RowSort(column: OverviewColumn.name.rawValue), writers: writers,
            retention: retention, now: now
        )
        #expect(again == rows)
        for column in OverviewColumn.allCases {
            for ascending in [true, false] {
                let order = names(column, ascending: ascending)
                #expect(order.count == 4 && order.contains(BuiltInTable.deviceEvents), "\(column) \(ascending)")
            }
        }
    }

    @Test("the quick search is one rule: the model's visible tables are the listing's searched tables")
    @MainActor
    func modelAgreesWithListing() async throws {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        let defaults = try #require(UserDefaults(suiteName: "overview-search-\(UUID().uuidString)"))
        let model = DataModel(runtime: nil, tables: database.userTables, defaults: defaults)
        await model.start()
        #expect(model.summaries.count >= 2)
        for term in ["", "  ", "DOOR", "read", "nothing-matches", " door "] {
            model.overviewSearch = term
            let expected = DataOverviewListing.searched(model.summaries, writers: model.writers, search: term)
            #expect(Set(model.visibleSummaries.map(\.name)) == Set(expected.map(\.name)), "search '\(term)'")
        }
    }

    @Test("the quick search matches a name or a writer, trimmed and case-insensitive")
    func searchedRule() {
        let tables = user
        func found(_ term: String) -> [String] {
            DataOverviewListing.searched(tables, writers: writers, search: term).map(\.name)
        }
        #expect(found("") == ["zulu", "alpha", "mid"])
        #expect(found("  ") == ["zulu", "alpha", "mid"])
        #expect(found(" ALP ") == ["alpha"])
        #expect(found("a_flow") == ["mid"], "by writer")
        #expect(found("nope").isEmpty)
    }
}
