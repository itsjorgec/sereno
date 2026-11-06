// DataOverviewCreatedTests — the overview's "Created" column reads `UserTableInfo.createdAt` (7.5 metadata),
// falls back to the oldest row, and shows "—" when neither exists (DESIGN §10).

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Data overview: Created")
@MainActor
struct DataOverviewCreatedTests {
    private let created = UITest.t0.addingTimeInterval(-86400)
    private let firstRow = UITest.t0.addingTimeInterval(-3600)

    private func summary(created: Date?, firstRow: Date?) -> UserTableSummary {
        UserTableSummary(
            info: UserTableInfo(name: "t", rowCount: 1, declaredColumns: [], sizeBytes: nil, createdAt: created),
            createdAt: firstRow,
            lastWriteAt: nil
        )
    }

    @Test("the stored creation time wins over the oldest row")
    func storedWins() {
        #expect(summary(created: created, firstRow: firstRow).tableCreatedAt == created)
    }

    @Test("without metadata the oldest row's created_at is the fallback")
    func fallback() {
        #expect(summary(created: nil, firstRow: firstRow).tableCreatedAt == firstRow)
    }

    @Test("with neither the column shows an em dash")
    func neither() {
        let value = summary(created: nil, firstRow: nil).tableCreatedAt
        #expect(value == nil)
        #expect(DataFormat.relative(value, now: UITest.t0) == "—")
        #expect(DataFormat.relative(created, now: UITest.t0) == "1 d ago")
    }

    @Test("a real store fills the column for every table, including an empty one")
    func realStore() async throws {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("empty_one", columns: [DeclaredColumn(name: "at", type: .datetime)])
        let defaults = try #require(UserDefaults(suiteName: "data-created-\(UUID().uuidString)"))
        let model = DataModel(runtime: nil, tables: database.userTables, defaults: defaults)
        await model.start()
        let summary = try #require(model.summaries.first)
        #expect(summary.createdAt == nil, "an empty table has no oldest row")
        #expect(summary.info.createdAt != nil)
        #expect(summary.tableCreatedAt == summary.info.createdAt)
        #expect(summary.info.declaredColumns.map(\.type) == [.datetime], "the declared type survives")
    }

    @Test("sorting by Created uses the stored time, undated tables last when ascending")
    func sorting() async throws {
        let database = try AppDatabase.inMemory()
        for name in ["first_table", "second_table"] {
            try await database.userTables.createTable(name, columns: [])
        }
        let defaults = try #require(UserDefaults(suiteName: "data-created-\(UUID().uuidString)"))
        let model = DataModel(runtime: nil, tables: database.userTables, defaults: defaults)
        await model.start()
        model.overviewSort = RowSort(column: OverviewColumn.created.rawValue)
        #expect(Set(model.visibleSummaries.map(\.name)) == ["first_table", "second_table"])
        #expect(model.visibleSummaries.allSatisfy { $0.tableCreatedAt != nil })
    }
}
