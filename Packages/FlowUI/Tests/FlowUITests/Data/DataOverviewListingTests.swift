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

    @Test("every column maps to its header comparator and back, in both directions")
    func comparatorMapping() {
        for column in OverviewColumn.allCases {
            for ascending in [true, false] {
                let comparator = DataOverviewView.comparator(for: column, ascending: ascending)
                #expect(DataOverviewView.column(for: comparator.keyPath) == column)
                #expect(comparator.order == (ascending ? .forward : .reverse))
            }
        }
        #expect(DataOverviewView.column(for: \DataOverviewRow.isBuiltIn) == nil)
    }
}
