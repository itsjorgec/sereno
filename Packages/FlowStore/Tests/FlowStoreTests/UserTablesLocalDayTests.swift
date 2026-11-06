import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// The header menus' day rule (D-106): every day is the user's local day. Swift cuts with an injected `TimeZone`;
/// SQL with SQLite's `'localtime'`, which follows the process's time zone. The SQL tests here compute their
/// expectations with `TimeZone.current`, so they hold in any zone; run them with `TZ=Pacific/Auckland` and
/// `TZ=America/Chicago` to see the cut move. The pure tests use fixed zones.
@Suite("Local days (D-106)")
struct UserTablesLocalDayTests {
    private static let chicago = TimeZone(identifier: "America/Chicago") ?? .gmt
    private static let auckland = TimeZone(identifier: "Pacific/Auckland") ?? .gmt

    private static func date(_ stamp: String) -> Date {
        StoreTimestamp.date(from: stamp) ?? Date(timeIntervalSince1970: 0)
    }

    // MARK: Swift

    @Test("19:00 in Chicago is still today there, though UTC has moved on")
    func eveningInChicago() {
        let evening = Self.date("2026-11-07T01:00:00.000Z") // 19:00 CST on 6 Nov
        #expect(RowListSQL.dayKey(of: evening, timeZone: Self.chicago) == "2026-11-06")
        #expect(RowListSQL.dayKey(of: evening, timeZone: .gmt) == "2026-11-07")
        #expect(RowListSQL.dayKey(of: evening, timeZone: Self.auckland) == "2026-11-07")
    }

    @Test("a daylight-saving change: each instant takes the offset in force at that instant")
    func daylightSaving() {
        // Chicago leaves CDT (-5) for CST (-6) at 02:00 on 1 Nov 2026.
        #expect(RowListSQL.dayKey(of: Self.date("2026-11-01T04:59:00.000Z"), timeZone: Self.chicago) == "2026-10-31")
        #expect(RowListSQL.dayKey(of: Self.date("2026-11-01T05:00:00.000Z"), timeZone: Self.chicago) == "2026-11-01")
        #expect(RowListSQL.dayKey(of: Self.date("2026-11-02T05:59:00.000Z"), timeZone: Self.chicago) == "2026-11-01")
        #expect(RowListSQL.dayKey(of: Self.date("2026-11-02T06:00:00.000Z"), timeZone: Self.chicago) == "2026-11-02")
        // Auckland enters NZDT (+13) on 27 Sep 2026.
        #expect(RowListSQL.dayKey(of: Self.date("2026-09-26T11:59:00.000Z"), timeZone: Self.auckland) == "2026-09-26")
        #expect(RowListSQL.dayKey(of: Self.date("2026-09-27T10:59:00.000Z"), timeZone: Self.auckland) == "2026-09-27")
        #expect(RowListSQL.dayKey(of: Self.date("2026-09-27T11:00:00.000Z"), timeZone: Self.auckland) == "2026-09-28")
    }

    @Test("day arithmetic on keys crosses months, years and leap days")
    func dayArithmetic() {
        #expect(RowListSQL.day("2026-11-06", plus: 1) == "2026-11-07")
        #expect(RowListSQL.day("2026-12-31", plus: 1) == "2027-01-01")
        #expect(RowListSQL.day("2028-03-01", plus: -1) == "2028-02-29")
        #expect(RowListSQL.day("2026-11-01", plus: -4) == "2026-10-28")
    }

    // MARK: SQL agrees with Swift in this process's zone

    @Test("SQLite's 'localtime' and Swift's TimeZone.current cut every instant into the same day")
    func sqlMatchesSwift() async throws {
        let database = try AppDatabase.inMemory()
        // Every 37 minutes across the 2026 changes of the US, Europe and New Zealand (and plain days around them).
        let windows = ["2026-03-06", "2026-03-27", "2026-04-03", "2026-09-25", "2026-10-23", "2026-10-30"]
        var instants: [Date] = []
        for start in windows {
            let first = Self.date("\(start)T00:00:00.000Z")
            instants += stride(from: 0.0, to: 4 * 86400, by: 37 * 60).map { first.addingTimeInterval($0) }
        }
        let stamps = instants.map(StoreTimestamp.string(from:))
        let sql = try await database.read { db in
            try stamps.map { try String.fetchOne(db, sql: "SELECT \(RowListSQL.dayKeySQL("?"))", arguments: [$0]) }
        }
        for (index, instant) in instants.enumerated() {
            #expect(
                sql[index] == RowListSQL.dayKey(of: instant, timeZone: .current),
                "\(stamps[index]) in \(TimeZone.current.identifier)"
            )
        }
    }

    // MARK: Conditions in SQL

    /// `log(at datetime)`: one row every 3 hours from 30 Oct to 4 Nov 2026 (across Chicago's change), a NULL and an
    /// empty text.
    private func makeLog() async throws -> (UserTables, [String]) {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("log", columns: [DeclaredColumn(name: "at", type: .datetime)])
        let start = Self.date("2026-10-30T00:00:00.000Z")
        let stamps = (0 ..< 48).map { StoreTimestamp.string(from: start.addingTimeInterval(Double($0) * 3 * 3600)) }
        for stamp in stamps {
            try await tables.insert(["at": .string(stamp)], into: "log")
        }
        try await tables.insert(["at": .null], into: "log")
        try await tables.insert(["at": .string("")], into: "log")
        return (tables, stamps)
    }

    private func ids(_ tables: UserTables, _ filter: RowFilter, now: Date = Date()) async throws -> [Int64] {
        try await tables.rows(
            in: "log", query: RowQuery(filters: [filter]), page: PageRequest(limit: 100), now: now
        ).rows.map(\.id)
    }

    private static func expected(_ stamps: [String], _ keep: (String) -> Bool) -> [Int64] {
        stamps.indices.filter { keep(RowListSQL.dayKey(of: date(stamps[$0]), timeZone: .current)) }
            .map { Int64($0 + 1) }
    }

    @Test("today is the local day of now")
    func today() async throws {
        let (tables, stamps) = try await makeLog()
        for now in ["2026-11-01T03:00:00.000Z", "2026-11-01T12:00:00.000Z", "2026-11-02T01:30:00.000Z"] {
            let day = RowListSQL.dayKey(of: Self.date(now), timeZone: .current)
            let got = try await ids(tables, RowFilter(column: "at", op: .today), now: Self.date(now))
            #expect(got == Self.expected(stamps) { $0 == day }, "now \(now)")
            #expect(!got.isEmpty)
        }
    }

    @Test("on From / To: whole local days, both included, either end open, ends in either order")
    func onDays() async throws {
        let (tables, stamps) = try await makeLog()
        struct Case {
            let from: String
            let to: String
            let keep: (String) -> Bool
        }
        let cases = [
            Case(from: "2026-10-31", to: "2026-11-01") { $0 >= "2026-10-31" && $0 <= "2026-11-01" },
            Case(from: "2026-11-01", to: "2026-10-31") { $0 >= "2026-10-31" && $0 <= "2026-11-01" },
            Case(from: "2026-11-01", to: "2026-11-01") { $0 == "2026-11-01" },
            Case(from: "2026-11-02", to: "") { $0 >= "2026-11-02" },
            Case(from: "", to: "2026-10-30") { $0 <= "2026-10-30" },
        ]
        for item in cases {
            let filter = RowFilter(column: "at", op: .onDays, value: item.from, secondValue: item.to)
            let got = try await ids(tables, filter)
            #expect(got == Self.expected(stamps, item.keep), "\(item.from) – \(item.to)")
        }
        for (from, to) in [("", ""), ("2026-11-1", ""), ("", "yesterday"), ("2026-02-30", "2026-03-01")] {
            await #expect(throws: RowQueryError.self, "\(from) – \(to)") {
                try await ids(tables, RowFilter(column: "at", op: .onDays, value: from, secondValue: to))
            }
        }
    }

    @Test("the day list and is any of agree on every local day, across the change")
    func listRoundTrip() async throws {
        let (tables, stamps) = try await makeLog()
        let list = try await tables.distinctValues(in: "log", column: "at")
        let local = stamps.map { RowListSQL.dayKey(of: Self.date($0), timeZone: .current) }
        #expect(list.values.map(\.value) == Set(local).sorted(by: >) + [nil])
        for entry in list.values {
            let got = try await ids(tables, RowFilter(column: "at", op: .isAnyOf, values: [entry.value]))
            #expect(got.count == entry.count, "\(entry.value ?? "(Empty)")")
        }
    }

    @Test("written offsets and bare dates are cut as instants (a bare date is midnight UTC, the store's rule)")
    func writtenForms() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("odd", columns: [DeclaredColumn(name: "at", type: .datetime)])
        let written = ["2026-11-06T23:30:00+02:00", "2026-11-06", "2026-11-06T12:00:00Z"]
        for stamp in written {
            try await tables.insert(["at": .string(stamp)], into: "odd")
        }
        let list = try await tables.distinctValues(in: "odd", column: "at")
        for (index, stamp) in written.enumerated() {
            let instant = try #require(TypeInference.timestamp(from: stamp).flatMap(StoreTimestamp.date(from:)))
            let day = RowListSQL.dayKey(of: instant, timeZone: .current)
            #expect(list.values.contains { $0.value == day }, "\(stamp)")
            let got = try await tables.rows(
                in: "odd", query: RowQuery(filters: [RowFilter(column: "at", op: .isAnyOf, values: [day])]),
                page: PageRequest(limit: 10)
            ).rows.map(\.id)
            #expect(got.contains(Int64(index + 1)), "\(stamp) is on \(day)")
        }
    }

    // MARK: Day labels and the day search

    @Test("the day label follows the locale's order and names")
    func labels() {
        #expect(DayLabelFormat(locale: Locale(identifier: "en_US"))
            .label(forDayKey: "2026-11-06") == "Fri, Nov 6, 2026")
        let british = DayLabelFormat(locale: Locale(identifier: "en_GB")).label(forDayKey: "2026-11-06") ?? ""
        #expect(british.hasPrefix("Fri") && british.hasSuffix("6 Nov 2026"), "\(british)")
        #expect(DayLabelFormat(locale: Locale(identifier: "en_US")).label(forDayKey: "2026-02-30") == nil)
        #expect(DayLabelFormat.parse("EEE d 'de' MMM y, ''y''") == [
            .field(.weekday), .literal(" "), .field(.day), .literal(" de "), .field(.monthShort), .literal(" "),
            .field(.year), .literal(", '"), .field(.year), .literal("'"),
        ])
        #expect(DayLabelFormat.parse("G y") == nil, "an era is not rendered: the fallback order is used")
    }

    @Test("SQL renders the same label as Swift, for every day of a year, in several locales")
    func labelParity() async throws {
        let database = try AppDatabase.inMemory()
        let keys = (0 ..< 400).map { RowListSQL.day("2026-01-01", plus: $0) } + ["2026-02-30", "abc"]
        for identifier in ["en_US", "en_GB", "fr_FR", "de_DE", "ja_JP", "es_ES"] {
            let format = DayLabelFormat(locale: Locale(identifier: identifier))
            let sql = try await database.read { db in
                try keys.map { key in
                    // Test keys are digits, dashes and letters, so a literal is safe here; the app passes a column.
                    let fragment = format.sql(key: "'\(key)'")
                    return try String.fetchOne(
                        db, sql: "SELECT \(fragment.sql)",
                        arguments: StatementArguments(fragment.arguments.map(\.databaseValue))
                    )
                }
            }
            for (index, key) in keys.enumerated() {
                #expect(sql[index] == format.label(forDayKey: key), "\(identifier) \(key)")
            }
        }
    }

    @Test("the value search finds a day by its label as well as by its key")
    func daySearch() async throws {
        let (tables, _) = try await makeLog()
        let english = DayLabelFormat(locale: Locale(identifier: "en_US"))
        func days(_ search: String) async throws -> [String?] {
            try await tables.distinctValues(in: "log", column: "at", valueSearch: search, dayLabels: english)
                .values.map(\.value)
        }
        let all = try await days("").compactMap(\.self)
        let november = all.filter { $0.hasPrefix("2026-11") }
        #expect(try await days("nov") == november, "the month's name, any case")
        #expect(try await days("2026-11") == november, "the key")
        let sunday = all.filter { english.label(forDayKey: $0)?.hasPrefix("Sun") == true }
        #expect(!sunday.isEmpty)
        #expect(try await days("sun, nov 1") == sunday.filter { $0 == "2026-11-01" })
        #expect(try await days("empt") == [nil])
        #expect(try await days("xyz").isEmpty)
    }

    @Test("the value search folds Unicode case on both sides, as the quick search; % and _ are plain text")
    func unicodeFold() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("names", columns: [DeclaredColumn(name: "name", type: .text)])
        for name in ["École", "école", "Ecole", "ÉTÉ", "50% off", "a_b", "ab"] {
            try await tables.insert(["name": .string(name)], into: "names")
        }
        func search(_ term: String) async throws -> [String?] {
            try await tables.distinctValues(in: "names", column: "name", valueSearch: term).values.map(\.value)
        }
        #expect(try await search("é") == ["École", "ÉTÉ", "école"], "é finds É and École")
        #expect(try await search("ÉC") == ["École", "école"], "É folds to é")
        #expect(try await search("cOLE").count == 3)
        #expect(try await search("%") == ["50% off"], "% is plain text")
        #expect(try await search("_") == ["a_b"], "_ is plain text")
    }
}
