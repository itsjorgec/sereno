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
            // A bare day and an instant on that day, both ways round (review F, finding 13).
            ("2026-09-21T13:00:00Z", "2026-09-21"), ("2026-09-21", "2026-09-21T13:00:00Z"),
            ("2026-09-21T12:00:00Z", "2026-09-20"), ("2026-10-01", "2026-09-21T12:00:00Z"),
        ]
        for (value, second) in dates {
            for op in RowFilter.Operator.operators(for: .datetime) where !op.takesValueList && op != .onDays {
                all.append(RowFilter(column: "at", op: op, value: value, secondValue: second))
            }
        }
        return all + listFilters
    }()

    /// "is any of" / "is none of" (D-106) over every type, with and without "(Empty)", and empty lists.
    private static let listFilters: [RowFilter] = {
        let lists: [(String, [[String?]])] = [
            ("label", [
                ["Kitchen"], ["kitchen"], [nil], ["Kitchen", nil], ["Caf\u{E9}"], ["Cafe\u{301}", "a_b"], [], [""],
            ]),
            ("n", [["10"], ["10.0", "-3"], ["1000"], [nil], ["0", nil], [], [" 15 "]]),
            ("flag", [["true"], ["false"], [nil], ["true", nil], []]),
            ("at", [
                ["2026-09-21"], ["2026-09-21", "2026-10-01"], [nil], ["2026-09-30", nil], [],
                // Not days: text the column holds as written (review F, finding 9); no fixture holds it.
                ["2026-9-21"], ["garbage", "2026-09-21"],
            ]),
        ]
        return lists.flatMap { column, values in
            values.flatMap { list in
                [RowFilter.Operator.isAnyOf, .isNoneOf].map { RowFilter(column: column, op: $0, values: list) }
            }
        }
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

    @Test("the list and day conditions pick the same rows in memory as in SQL (D-106)")
    func listParity() async throws {
        let (tables, ids) = try await makeTable()
        // Local days: SQL's 'localtime' and the matcher's `TimeZone.current` are the same zone in this process.
        let days = [RowFilter(column: "at", op: .today), RowFilter(column: "at", op: .last30Days)]
            + [
                ("2026-09-21", "2026-09-30"),
                ("2026-09-30", "2026-09-21"),
                ("2026-09-14", ""),
                ("", "2026-09-20"),
                ("2026-10-01", "2026-10-01"),
            ]
            .map { RowFilter(column: "at", op: .onDays, value: $0.0, secondValue: $0.1) }
        for filter in Self.listFilters + days {
            let sql = try await sqlIDs(filter, in: tables)
            let memory = memoryIDs(filter, ids: ids)
            #expect(sql == memory, "\(filter.column) \(filter.op.label) \(filter.values)")
        }
    }

    @Test("a column's value list is the same from SQL and from memory: values, counts, order")
    func valueListParity() async throws {
        let (tables, _) = try await makeTable()
        for column in Self.columns {
            for (search, others) in [
                ("", [RowFilter]()), ("a", []), ("emp", []), ("é", []), ("É", []), ("ä", []), ("%", []), ("_", []),
                ("", [RowFilter(column: "flag", op: .isTrue)]),
            ] where column.id != others.first?.column {
                let sql = try await tables.distinctValues(
                    in: "parity", column: column.id, filters: others, valueSearch: search, now: Self.now
                )
                let memory = TableValueLister.values(
                    rows: Self.fixtures, column: column,
                    query: TableValueQuery(column: column.id, search: search, otherFilters: others),
                    now: Self.now, table: TableRowValues(columns: Self.columns, value: Self.value)
                )
                let label = "\(column.id) “\(search)” \(others.map(\.op.label))"
                #expect(memory.items.map(\.value) == sql.values.map(\.value), "\(label)")
                #expect(memory.items.map(\.count) == sql.values.map(\.count), "\(label)")
                #expect(memory.distinctCount == sql.distinctCount && memory.rowCount == sql.rowCount, "\(label)")
            }
        }
    }

    @Test("Search values folds Unicode case the same in SQL and in memory: é lists É and École")
    func unicodeValueSearch() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("names", columns: [DeclaredColumn(name: "name", type: .text)])
        let names: [String?] = ["École", "école", "Ecole", "É", "Cafe\u{301}", "STRASSE", "50% off", "a_b", nil]
        for name in names {
            try await tables.insert(.object(["name": name.map(JSONValue.string) ?? .null]), into: "names")
        }
        let column = TableFilterColumn(id: "name", title: "name", type: .text)
        for search in ["é", "É", "ÉC", "cole", "\u{301}", "strasse", "%", "_", "emp"] {
            let sql = try await tables.distinctValues(in: "names", column: "name", valueSearch: search, now: Self.now)
            let memory = TableValueLister.values(
                rows: names, column: column, query: TableValueQuery(column: "name", search: search), now: Self.now,
                table: TableRowValues(columns: [column]) { name, _ in .text(name) }
            )
            #expect(memory.items.map(\.value) == sql.values.map(\.value), "“\(search)”")
            #expect(memory.items.map(\.count) == sql.values.map(\.count), "“\(search)”")
        }
        let accented = try await tables.distinctValues(in: "names", column: "name", valueSearch: "é", now: Self.now)
        #expect(accented.values.map(\.value) == ["É", "École", "école"])
    }

    @Test("a value SQL refuses matches nothing in memory")
    func refused() async throws {
        let (tables, ids) = try await makeTable()
        let refused = [
            RowFilter(column: "n", op: .eq, value: "abc"),
            RowFilter(column: "n", op: .between, value: "1", secondValue: ""),
            RowFilter(column: "at", op: .before, value: "yesterday"),
            RowFilter(column: "at", op: .between, value: "2026-09-01", secondValue: "2026-9-3"),
            RowFilter(column: "flag", op: .isNoneOf, values: ["yes"]),
            RowFilter(column: "at", op: .onDays),
            RowFilter(column: "at", op: .onDays, value: "2026-9-21"),
            RowFilter(column: "at", op: .onDays, value: "2026-09-21T12:00:00Z"),
            RowFilter(column: "label", op: .isNoneOf, values: (0 ... RowListSQL.maxValues).map { "\($0)" }),
        ]
        for filter in refused {
            await #expect(throws: RowQueryError.self) { try await sqlIDs(filter, in: tables) }
            #expect(memoryIDs(filter, ids: ids).isEmpty)
            let column = try #require(Self.columns.first { $0.id == filter.column })
            #expect(TableFilterMatcher.problem(with: filter, column: column) != nil)
        }
    }
}
