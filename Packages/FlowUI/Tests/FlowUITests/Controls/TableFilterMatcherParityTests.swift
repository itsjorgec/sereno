// TableFilterMatcherParityTests — D-103: the in-memory matcher and FlowStore's SQL agree. The same fixture rows go
// into an in-memory user table and into the matcher; every operator of every type picks the same rows in both, and a
// filter SQL refuses (an unreadable value) matches nothing in memory.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Table filter parity with SQL")
struct TableFilterMatcherParityTests {
    private struct Fixture {
        var label: String?
        var n: Double?
        var flag: Bool?
        var at: String?
    }

    private static let now = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21T13:33:20Z

    private static let fixtures: [Fixture] = [
        Fixture(label: "Kitchen", n: 10, flag: true, at: "2026-09-21T12:00:00.000Z"),
        Fixture(label: "kitchen sink", n: 10.5, flag: false, at: "2026-09-20T13:33:20.000Z"),
        Fixture(label: "", n: -3, flag: nil, at: "2026-09-14T13:33:20.000Z"),
        Fixture(label: nil, n: nil, flag: true, at: nil),
        Fixture(label: "Ärger 50%", n: 0, flag: false, at: "2026-09-30T00:00:00.000Z"),
        Fixture(label: "Caf\u{E9}", n: 20, flag: nil, at: "2026-09-01T00:00:00.000Z"),
        Fixture(label: "Cafe\u{301}", n: 1e3, flag: true, at: "2026-10-01T09:00:00.250Z"),
        Fixture(label: "a_b", n: 15, flag: false, at: "2026-09-21T13:33:21.000Z"),
    ]

    private static let columns = [
        TableFilterColumn(id: "label", title: "label", type: .text),
        TableFilterColumn(id: "n", title: "n", type: .number),
        TableFilterColumn(id: "flag", title: "flag", type: .boolean),
        TableFilterColumn(id: "at", title: "at", type: .datetime),
    ]

    private static func value(_ fixture: Fixture, _ column: String) -> TableFilterValue {
        switch column {
        case "label": .text(fixture.label)
        case "n": fixture.n.map { .number($0) } ?? .none
        case "flag": fixture.flag.map { .boolean($0) } ?? .none
        default: .date(fixture.at.flatMap(StoreTimestamp.date(from:)))
        }
    }

    /// Filters covering every operator of the four types, and their edge values.
    private static let filters: [RowFilter] = {
        var all: [RowFilter] = []
        for text in ["Kitchen", "kitchen", "", "Caf\u{E9}", "%", "_", "ä", "Ä", "KIT", "sink"] {
            for op in RowFilter.Operator.operators(for: .text) {
                all.append(RowFilter(column: "label", op: op, value: text))
            }
        }
        for (value, second) in [("10", "20"), ("20", "10"), (" 10.5 ", "0"), ("-3", "1e3"), ("0", "0")] {
            for op in RowFilter.Operator.operators(for: .number) {
                all.append(RowFilter(column: "n", op: op, value: value, secondValue: second))
            }
        }
        for op in RowFilter.Operator.operators(for: .boolean) {
            all.append(RowFilter(column: "flag", op: op))
        }
        let dates = [
            ("2026-09-21", "2026-09-30"), ("2026-09-30", "2026-09-01"), ("2026-09-21T12:00:00Z", "2026-10-01"),
            ("2026-09-14T13:33:20.000Z", "2026-09-20T13:33:20.000Z"),
        ]
        for (value, second) in dates {
            for op in RowFilter.Operator.operators(for: .datetime) {
                all.append(RowFilter(column: "at", op: op, value: value, secondValue: second))
            }
        }
        return all
    }()

    private func makeTable() async throws -> (UserTables, [Int64]) {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("parity", columns: [
            DeclaredColumn(name: "label", type: .text), DeclaredColumn(name: "n", type: .number),
            DeclaredColumn(name: "flag", type: .boolean), DeclaredColumn(name: "at", type: .datetime),
        ])
        var ids: [Int64] = []
        for fixture in Self.fixtures {
            var object: [String: JSONValue] = [:]
            object["label"] = fixture.label.map(JSONValue.string)
            object["n"] = fixture.n.map(JSONValue.number)
            object["flag"] = fixture.flag.map(JSONValue.bool)
            object["at"] = fixture.at.map(JSONValue.string)
            try await ids.append(tables.insert(.object(object), into: "parity"))
        }
        return (tables, ids)
    }

    private func sqlIDs(_ filter: RowFilter, in tables: UserTables) async throws -> Set<Int64> {
        let page = try await tables.rows(
            in: "parity", query: RowQuery(filters: [filter]), page: PageRequest(limit: 100), now: Self.now
        )
        return Set(page.rows.map(\.id))
    }

    private func memoryIDs(_ filter: RowFilter, ids: [Int64]) -> Set<Int64> {
        Set(zip(Self.fixtures, ids).filter { fixture, _ in
            TableFilterMatcher.matchesAll([filter], columns: Self.columns, now: Self.now) { Self.value(fixture, $0) }
        }.map(\.1))
    }

    @Test("every operator picks the same rows in memory as in SQL")
    func parity() async throws {
        let (tables, ids) = try await makeTable()
        #expect(Self.filters.count > 100)
        for filter in Self.filters {
            let sql = try await sqlIDs(filter, in: tables)
            let memory = memoryIDs(filter, ids: ids)
            #expect(sql == memory, "\(filter.column) \(filter.op.label) “\(filter.value)” “\(filter.secondValue)”")
        }
    }

    @Test("a value SQL refuses matches nothing in memory")
    func refused() async throws {
        let (tables, ids) = try await makeTable()
        let refused = [
            RowFilter(column: "n", op: .eq, value: "abc"),
            RowFilter(column: "n", op: .between, value: "1", secondValue: ""),
            RowFilter(column: "at", op: .before, value: "yesterday"),
            RowFilter(column: "at", op: .between, value: "2026-09-01", secondValue: "2026-9-3"),
        ]
        for filter in refused {
            await #expect(throws: RowQueryError.self) { try await sqlIDs(filter, in: tables) }
            #expect(memoryIDs(filter, ids: ids).isEmpty)
            let column = try #require(Self.columns.first { $0.id == filter.column })
            #expect(TableFilterMatcher.problem(with: filter, column: column) != nil)
        }
    }
}
