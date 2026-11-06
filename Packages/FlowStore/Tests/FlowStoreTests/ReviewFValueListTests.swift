// ReviewFValueListTests — the value-list findings of review F (2026-11-06) on the store side: every listed number,
// date and integer key selects exactly its rows; the value search reads the label shown; a mixed "between" keeps a
// day whole; the quick search folds Unicode case; a cancelled read stops.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Review F: value lists, keys and searches")
struct ReviewFValueListTests {
    private let now = StoreTimestamp.date(from: "2026-11-06T12:00:00.000Z") ?? Date()

    private func ids(_ tables: UserTables, _ table: String, _ query: RowQuery) async throws -> [Int64] {
        try await tables.rows(in: table, query: query, page: PageRequest(limit: 500), now: now).rows.map(\.id)
    }

    /// Every entry of `column`'s list, ticked alone, selects exactly its count; "none of" it selects the rest.
    private func expectRoundTrip(_ tables: UserTables, _ table: String, _ column: String) async throws {
        let all = try await ids(tables, table, RowQuery()).count
        let list = try await tables.distinctValues(in: table, column: column, now: now)
        #expect(!list.values.isEmpty)
        for entry in list.values {
            let label = "\(column) \(entry.value ?? "(Empty)")"
            let any = try await ids(tables, table, RowQuery(filters: [
                RowFilter(column: column, op: .isAnyOf, values: [entry.value]),
            ]))
            #expect(any.count == entry.count, "\(label)")
            let none = try await ids(tables, table, RowQuery(filters: [
                RowFilter(column: column, op: .isNoneOf, values: [entry.value]),
            ]))
            #expect(none.count == all - entry.count, "\(label)")
        }
    }

    // MARK: Finding 10: numbers

    @Test("the value search on numbers reads the label shown, not SQLite's text for the number")
    func numberSearch() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("nums", columns: [DeclaredColumn(name: "n", type: .number)])
        for number in [12, 12.0, 1e16, 0.1 + 0.2, -7.25, 1.5e300, 1e15] {
            try await tables.insert(["n": .number(number)], into: "nums")
        }
        func search(_ term: String) async throws -> [String?] {
            try await tables.distinctValues(in: "nums", column: "n", valueSearch: term, now: now).values.map(\.value)
        }
        let everything = try await search("")
        #expect(everything == ["-7.25", "0.30000000000000004", "12", "1000000000000000.0", "1e+16", "1.5e+300"])
        #expect(try await search("12.0").isEmpty, "12 is shown as “12”")
        #expect(try await search("12") == ["12"])
        let exponents = try await search("e+")
        #expect(exponents == ["1e+16", "1.5e+300"], "SQLite writes 1e16 as 10000000000000000.0")
        #expect(try await search("0.3") == ["0.30000000000000004"])
        #expect(try await tables.distinctValues(in: "nums", column: "n", now: now).values.first { $0.value == "12" }?
            .count == 2)
        try await expectRoundTrip(tables, "nums", "n")
    }

    @Test("an integer past 2^53 keeps its digits in the list, in the tick and in the SQL argument")
    func exactIntegers() async throws {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        try await tables.createTable("big", columns: [DeclaredColumn(name: "n", type: .number)])
        for _ in 0 ..< 3 {
            try await tables.insert(["n": .number(1)], into: "big")
        }
        // Ids are INTEGER: the one place a stored number is an exact 64-bit integer.
        let above: Int64 = 9_007_199_254_740_993 // 2^53 + 1, which a Double rounds to 2^53
        try await database.write { db in
            try db.execute(sql: "UPDATE user_big SET id = ? WHERE id = 1", arguments: [above])
            try db.execute(sql: "UPDATE user_big SET id = ? WHERE id = 2", arguments: [above - 1])
        }
        let keys = try await tables.distinctValues(in: "big", column: "id", now: now).values.map(\.value)
        #expect(keys == ["3", "9007199254740992.0", "9007199254740993"])
        for (key, id) in [("9007199254740993", above), ("9007199254740992.0", above - 1), ("3", 3)] {
            let matched = try await ids(tables, "big", RowQuery(filters: [
                RowFilter(column: "id", op: .isAnyOf, values: [key]),
            ]))
            #expect(matched == [id], "\(key)")
        }
        let found = try await tables.distinctValues(in: "big", column: "id", valueSearch: "740993", now: now)
        #expect(found.values.map(\.value) == ["9007199254740993"])
        #expect(RowListSQL.integerKey(above) == "9007199254740993")
        #expect(RowListSQL.integerKey(12) == "12")
        #expect(RowListSQL.integerKey(1_000_000_000_000_000) == RowListSQL.numberKey(1e15))
        #expect(RowListSQL.numberKey(text: "9007199254740993") == "9007199254740993")
        #expect(RowListSQL.key(from: .string("9007199254740993"), type: .number) == "9007199254740993")
        try await expectRoundTrip(tables, "big", "id")
    }

    // MARK: Finding 9: text in a date column

    @Test("text in a date column that is not a date is listed as written, and ticking it selects its rows")
    func dateColumnText() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("days", columns: [DeclaredColumn(name: "at", type: .datetime)])
        let cells: [JSONValue?] = [
            .string("2026-11-06T10:00:00.000Z"), .string("garbage"), .string("garbage"), .string("20261106T100000Z"),
            .string(""), nil,
        ]
        for cell in cells {
            try await tables.insert(.object(cell.map { ["at": $0] } ?? [:]), into: "days")
        }
        let keys = try await tables.distinctValues(in: "days", column: "at", now: now).values
        #expect(keys.contains { $0.value == "garbage" && $0.count == 2 })
        #expect(try await ids(tables, "days", RowQuery(filters: [
            RowFilter(column: "at", op: .isAnyOf, values: ["garbage"]),
        ])) == [2, 3])
        try await expectRoundTrip(tables, "days", "at")
    }

    // MARK: Finding 13: a day and an instant in one "between"

    @Test("between an instant and the bare day it falls on keeps the day whole on its side")
    func mixedBetween() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("log", columns: [DeclaredColumn(name: "at", type: .datetime)])
        let start = StoreTimestamp.date(from: "2026-11-04T00:00:00.000Z") ?? Date()
        let instants = (0 ..< 120).map { start.addingTimeInterval(Double($0) * 3600) }
        for instant in instants {
            try await tables.insert(["at": .string(StoreTimestamp.string(from: instant))], into: "log")
        }
        let cut = StoreTimestamp.date(from: "2026-11-06T10:00:00.000Z") ?? Date()
        // The local day 10:00Z falls on, in this process's zone (SQLite's 'localtime' too).
        let day = RowListSQL.dayKey(of: cut, timeZone: .current)
        func expected(_ keep: (Date, String) -> Bool) -> [Int64] {
            instants.indices.filter { keep(instants[$0], RowListSQL.dayKey(of: instants[$0], timeZone: .current)) }
                .map { Int64($0 + 1) }
        }
        func between(_ first: String, _ second: String) async throws -> [Int64] {
            try await ids(tables, "log", RowQuery(filters: [
                RowFilter(column: "at", op: .between, value: first, secondValue: second),
            ]))
        }
        let fromCut = expected { instant, rowDay in instant >= cut && rowDay <= day }
        let toCut = expected { instant, rowDay in rowDay >= day && instant <= cut }
        #expect(!fromCut.isEmpty && !toCut.isEmpty && fromCut != toCut)
        #expect(try await between("2026-11-06T10:00:00Z", day) == fromCut, "10:00 to the end of the day")
        #expect(try await between(day, "2026-11-06T10:00:00Z") == toCut, "the start of the day to 10:00")
        // An instant wholly after the day, or a day wholly after the instant, still swaps.
        let next = RowListSQL.day(day, plus: 2)
        #expect(try await between(next, "2026-11-06T10:00:00Z") == expected { instant, rowDay in
            instant >= cut && rowDay <= next
        })
        let before = RowListSQL.day(day, plus: -2)
        #expect(try await between("2026-11-06T10:00:00Z", before) == expected { instant, rowDay in
            rowDay >= before && instant <= cut
        })
        // The bounds themselves, in a fixed zone.
        let chicago = try #require(TimeZone(identifier: "America/Chicago"))
        let filter = RowFilter(column: "at", op: .between, value: "2026-11-06T03:00:00Z", secondValue: "2026-11-05")
        // 03:00Z on 6 Nov is 21:00 on 5 Nov in Chicago: inside the day, so the order typed stands.
        let (low, high) = try RowListSQL.dateBounds(filter, column: "at", timeZone: chicago)
        #expect(low == .instant("2026-11-06T03:00:00.000Z") && high == .day("2026-11-05"))
        // In UTC that instant is after all of 5 Nov: the ends swap.
        let (utcLow, _) = try RowListSQL.dateBounds(filter, column: "at", timeZone: .gmt)
        #expect(utcLow == .day("2026-11-05"))
    }

    // MARK: Finding 11: Unicode case in the quick search

    @Test("the quick search folds Unicode case on both sides, as the in-memory tables do")
    func unicodeQuickSearch() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("names", columns: [DeclaredColumn(name: "name", type: .text)])
        for name in ["École", "ÉCOLE", "ecole", "Straße"] {
            try await tables.insert(["name": .string(name)], into: "names")
        }
        #expect(try await ids(tables, "names", RowQuery(search: "é")) == [1, 2])
        #expect(try await ids(tables, "names", RowQuery(search: "ÉC")) == [1, 2], "É found nothing before")
        #expect(try await ids(tables, "names", RowQuery(search: "ec")) == [3])
        #expect(try await ids(tables, "names", RowQuery(search: "STRASSE")).isEmpty, "case, not equivalence")
        #expect(try await ids(tables, "names", RowQuery(search: "STRAßE")) == [4])
    }

    @Test("FlowStore's SQL functions exist on every connection, a file pool's readers included")
    func functionsOnReaders() async throws {
        try await withTemporaryDatabase { database in
            let result = try await database.userTables.query(
                sql: "SELECT sereno_lower(?) AS lower, sereno_number_key(?) AS big, sereno_number_key(?) AS real",
                arguments: [.text("ÉCOLE"), .integer(9_007_199_254_740_993), .number(12)]
            )
            #expect(result.rows == [[.string("école"), .string("9007199254740993"), .string("12")]])
            let plain = try await database.read { db in
                try Int.fetchOne(db, sql: "SELECT sereno_lower('Ä') = 'ä' AND sereno_number_key(NULL) IS NULL")
            }
            #expect(plain == 1)
        }
    }

    // MARK: Finding 15: cancellation

    @Test("a cancelled read stops SQLite mid-statement (GRDB interrupts it), and a cancelled list never starts")
    func cancellation() async throws {
        let database = try AppDatabase.inMemory()
        let (started, signal) = AsyncStream<Void>.makeStream()
        // A gate the statement calls once, so the test cancels only after SQLite is stepping.
        try await database.write { db in
            db.add(function: DatabaseFunction("review_gate", argumentCount: 0, pure: false) { _ in
                signal.yield()
                return 1
            })
        }
        // About two billion steps: minutes, unless the cancellation interrupts it.
        let sql = "WITH RECURSIVE c(x) AS (SELECT review_gate() UNION ALL SELECT x + 1 FROM c WHERE x < 2000000000)"
            + " SELECT max(x) FROM c"
        let (ended, end) = AsyncStream<String>.makeStream()
        let read = Task {
            do {
                _ = try await database.userTables.query(sql: sql, arguments: [], limit: 1)
                end.yield("finished")
            } catch {
                end.yield(error is CancellationError ? "cancelled" : "failed: \(error)")
            }
        }
        let didStart = await bounded(seconds: 5) {
            var iterator = started.makeAsyncIterator()
            return await iterator.next() != nil
        }
        #expect(didStart == true, "the statement never started")
        let clock = ContinuousClock()
        let begun = clock.now
        read.cancel()
        let outcome = await bounded(seconds: 5) {
            var iterator = ended.makeAsyncIterator()
            return await iterator.next()
        }
        #expect(outcome == "cancelled", "the read did not stop within 5 s of its cancellation")
        #expect(clock.now - begun < .seconds(5))
        // The connection is usable afterwards.
        #expect(try await database.read { db in try Int.fetchOne(db, sql: "SELECT 1") } == 1)

        let tables = database.userTables
        try await tables.createTable("t", columns: [DeclaredColumn(name: "a", type: .text)])
        let list = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await tables.distinctValues(in: "t", column: "a")
        }
        await #expect(throws: CancellationError.self) { try await list.value }
    }

    /// `body`'s result, or `nil` once `seconds` have passed (`body` must return when cancelled, as an `AsyncStream`
    /// iterator does).
    private func bounded<T: Sendable>(seconds: Double, _ body: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await body() }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next().flatMap(\.self)
            group.cancelAll()
            return first
        }
    }
}
