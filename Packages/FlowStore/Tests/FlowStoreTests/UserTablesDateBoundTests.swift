import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// "before", "after" and "between" on a date column (2026-11-06): a bare date is the user's local day, by the same
/// two conditions as "on"; a timestamp is an instant, exactly as before. The SQL tests compute their expectations
/// with `TimeZone.current`, so they hold in any zone; run them with `TZ=Pacific/Auckland` and `TZ=America/Chicago`.
@Suite("Date bounds: before, after, between (local days)")
struct UserTablesDateBoundTests {
    private static func date(_ stamp: String) -> Date {
        StoreTimestamp.date(from: stamp) ?? Date(timeIntervalSince1970: 0)
    }

    // MARK: Pure

    @Test("a bare date is a day, a timestamp an instant, anything else is refused")
    func bounds() throws {
        #expect(try RowListSQL.dateBound(" 2026-11-06 ", column: "at") == .day("2026-11-06"))
        #expect(try RowListSQL.dateBound("2026-11-06T18:00:00Z", column: "at")
            == .instant("2026-11-06T18:00:00.000Z"))
        #expect(try RowListSQL.dateBound("2026-11-06T12:00:00-06:00", column: "at")
            == .instant("2026-11-06T18:00:00.000Z"))
        for text in ["", "yesterday", "2026-11-6", "2026-11-06T18:00:00", "2026-11-06 18:00:00Z"] {
            #expect(throws: RowQueryError.self, "\(text)") { try RowListSQL.dateBound(text, column: "at") }
        }
        let swapped = RowFilter(column: "at", op: .between, value: "2026-11-06", secondValue: "2026-11-01")
        #expect(try RowListSQL.dateBounds(swapped, column: "at") == (.day("2026-11-01"), .day("2026-11-06")))
    }

    @Test("a timestamp keeps the SQL it had: <, >, BETWEEN on the stored text")
    func instantSQLUnchanged() throws {
        func sql(_ op: RowFilter.Operator, _ value: String, _ second: String = "") throws -> RowListSQL.Fragment {
            try RowListSQL.dateCondition(
                RowFilter(column: "at", op: op, value: value, secondValue: second), expression: "\"at\"", column: "at"
            )
        }
        let before = try sql(.before, "2026-11-06T18:00:00Z")
        #expect(before.sql == "\"at\" < ?" && before.arguments == [.text("2026-11-06T18:00:00.000Z")])
        let after = try sql(.after, "2026-11-06T18:00:00Z")
        #expect(after.sql == "\"at\" > ?" && after.arguments == [.text("2026-11-06T18:00:00.000Z")])
        let between = try sql(.between, "2026-11-06T00:00:00Z", "2026-11-01T00:00:00Z")
        #expect(between.sql == "\"at\" BETWEEN ? AND ?")
        #expect(between.arguments == [.text("2026-11-01T00:00:00.000Z"), .text("2026-11-06T00:00:00.000Z")])
    }

    @Test("a bare date bounds the raw text by four days either side, so an index on the column stays usable")
    func daySQLShape() throws {
        func sql(_ op: RowFilter.Operator, _ value: String, _ second: String = "") throws -> RowListSQL.Fragment {
            try RowListSQL.dateCondition(
                RowFilter(column: "at", op: op, value: value, secondValue: second), expression: "\"at\"", column: "at"
            )
        }
        let before = try sql(.before, "2026-11-06")
        #expect(before.sql == "(\"at\" < ? AND date(\"at\", 'localtime') < ?)")
        #expect(before.arguments == [.text("2026-11-10"), .text("2026-11-06")])
        let after = try sql(.after, "2026-11-06")
        #expect(after.sql == "(\"at\" >= ? AND date(\"at\", 'localtime') > ?)")
        #expect(after.arguments == [.text("2026-11-02"), .text("2026-11-06")])
        let between = try sql(.between, "2026-11-06", "2026-11-01")
        #expect(between.arguments == [
            .text("2026-10-28"),
            .text("2026-11-01"),
            .text("2026-11-11"),
            .text("2026-11-06"),
        ])
    }

    // MARK: SQL, in this process's zone

    /// `log(at datetime)`: one row every 3 hours from 28 Oct to 4 Nov 2026 (across Chicago's change), a NULL and an
    /// empty text.
    private func makeLog() async throws -> (UserTables, [String]) {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("log", columns: [DeclaredColumn(name: "at", type: .datetime)])
        let start = Self.date("2026-10-28T00:00:00.000Z")
        let stamps = (0 ..< 64).map { StoreTimestamp.string(from: start.addingTimeInterval(Double($0) * 3 * 3600)) }
        for stamp in stamps {
            try await tables.insert(["at": .string(stamp)], into: "log")
        }
        try await tables.insert(["at": .null], into: "log")
        try await tables.insert(["at": .string("")], into: "log")
        return (tables, stamps)
    }

    private func ids(_ tables: UserTables, _ filter: RowFilter) async throws -> [Int64] {
        try await tables.rows(in: "log", query: RowQuery(filters: [filter]), page: PageRequest(limit: 100)).rows
            .map(\.id)
    }

    private static func expected(_ stamps: [String], _ keep: (_ day: String, _ instant: Date) -> Bool) -> [Int64] {
        stamps.indices.filter {
            let instant = date(stamps[$0])
            return keep(RowListSQL.dayKey(of: instant, timeZone: .current), instant)
        }.map { Int64($0 + 1) }
    }

    @Test("bare dates are whole local days: before D, after D, between A and B (both included, either order)")
    func localDays() async throws {
        let (tables, stamps) = try await makeLog()
        let cases: [(RowFilter, (String) -> Bool)] = [
            (RowFilter(column: "at", op: .before, value: "2026-11-01"), { $0 < "2026-11-01" }),
            (RowFilter(column: "at", op: .after, value: "2026-11-01"), { $0 > "2026-11-01" }),
            (
                RowFilter(column: "at", op: .between, value: "2026-10-31", secondValue: "2026-11-02"),
                { $0 >= "2026-10-31" && $0 <= "2026-11-02" }
            ),
            (
                RowFilter(column: "at", op: .between, value: "2026-11-02", secondValue: "2026-10-31"),
                { $0 >= "2026-10-31" && $0 <= "2026-11-02" }
            ),
            (
                RowFilter(column: "at", op: .between, value: "2026-11-01", secondValue: "2026-11-01"),
                { $0 == "2026-11-01" }
            ),
        ]
        for (filter, keep) in cases {
            let got = try await ids(tables, filter)
            #expect(got == Self.expected(stamps) { day, _ in keep(day) }, "\(filter.op) \(filter.value)")
            #expect(!got.isEmpty)
        }
    }

    @Test("between two bare dates selects exactly what on From / To selects")
    func betweenIsOn() async throws {
        let (tables, _) = try await makeLog()
        for (from, to) in [("2026-10-30", "2026-11-01"), ("2026-11-02", "2026-11-02"), ("2026-11-03", "2026-10-29")] {
            let between = try await ids(
                tables, RowFilter(column: "at", op: .between, value: from, secondValue: to)
            )
            let on = try await ids(tables, RowFilter(column: "at", op: .onDays, value: from, secondValue: to))
            #expect(between == on, "\(from) – \(to)")
        }
    }

    @Test("timestamps stay instants; a mixed between takes each end by its own kind")
    func instants() async throws {
        let (tables, stamps) = try await makeLog()
        let cut = Self.date("2026-11-01T06:00:00.000Z")
        // Unchanged, and so still true: "before <timestamp>" compares text, so an empty cell ('' < anything) matches;
        // the in-memory matcher has no empty date cells. A bare date excludes it (the local day of '' is NULL).
        let empty = Int64(stamps.count + 2)
        #expect(try await ids(tables, RowFilter(column: "at", op: .before, value: "2026-11-01T06:00:00Z"))
            == Self.expected(stamps) { _, instant in instant < cut } + [empty])
        #expect(try await ids(tables, RowFilter(column: "at", op: .before, value: "2026-11-01"))
            .contains(empty) == false)
        #expect(try await ids(tables, RowFilter(column: "at", op: .after, value: "2026-11-01T01:00:00-05:00"))
            == Self.expected(stamps) { _, instant in instant > cut })
        let end = Self.date("2026-11-02T00:00:00.000Z")
        #expect(try await ids(tables, RowFilter(
            column: "at", op: .between, value: "2026-11-02T00:00:00Z", secondValue: "2026-11-01T06:00:00Z"
        )) == Self.expected(stamps) { _, instant in instant >= cut && instant <= end })
        #expect(try await ids(tables, RowFilter(
            column: "at", op: .between, value: "2026-10-31", secondValue: "2026-11-02T00:00:00Z"
        )) == Self.expected(stamps) { day, instant in day >= "2026-10-31" && instant <= end })
    }

    @Test("an unreadable value is refused before any SQL runs")
    func refused() async throws {
        let (tables, _) = try await makeLog()
        for filter in [
            RowFilter(column: "at", op: .before, value: "yesterday"),
            RowFilter(column: "at", op: .after, value: "2026-11-06T18:00:00"),
            RowFilter(column: "at", op: .between, value: "2026-11-01", secondValue: ""),
        ] {
            await #expect(throws: RowQueryError.self, "\(filter.op)") { try await ids(tables, filter) }
        }
    }

    @Test("the value list's other filters use the same rule")
    func valueListOtherFilters() async throws {
        let (tables, stamps) = try await makeLog()
        let list = try await tables.distinctValues(
            in: "log", column: "at",
            filters: [RowFilter(column: "at", op: .between, value: "2026-10-31", secondValue: "2026-11-01")]
        )
        let days = Set(stamps.map { RowListSQL.dayKey(of: Self.date($0), timeZone: .current) })
            .filter { $0 >= "2026-10-31" && $0 <= "2026-11-01" }
        #expect(list.values.map(\.value) == days.sorted(by: >))
    }
}
