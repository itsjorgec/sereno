import FlowEngine
@testable import FlowStore
import Foundation
import Testing

/// The header menus' conditions and value lists over a user table (D-106).
@Suite("UserTables value lists and list conditions")
struct UserTablesValueListTests {
    /// `readings(room text, temperature_c number, motion boolean, seen_at datetime, payload json)`.
    private func makeReadings() async throws -> UserTables {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("readings", columns: [
            DeclaredColumn(name: "room", type: .text),
            DeclaredColumn(name: "temperature_c", type: .number),
            DeclaredColumn(name: "motion", type: .boolean),
            DeclaredColumn(name: "seen_at", type: .datetime),
            DeclaredColumn(name: "payload", type: .json),
        ])
        let rows: [JSONValue] = [
            ["room": "attic", "temperature_c": 21.5, "motion": true, "seen_at": "2026-09-28T10:00:00.000Z"],
            ["room": "garage", "temperature_c": 12, "motion": false, "seen_at": "2026-09-29T10:00:00.000Z"],
            ["room": "Attic", "temperature_c": 30.25, "motion": false, "seen_at": "2026-09-30T09:00:00.000Z"],
            ["room": "attic", "temperature_c": 12, "motion": true, "seen_at": "2026-09-30T11:00:00.000Z"],
            ["room": "", "temperature_c": 15],
            ["temperature_c": 2],
        ]
        for row in rows {
            try await tables.insert(row, into: "readings")
        }
        return tables
    }

    private let now = StoreTimestamp.date(from: "2026-09-30T12:00:00.000Z") ?? Date()

    private func ids(_ tables: UserTables, _ filters: [RowFilter]) async throws -> [Int64] {
        try await tables.rows(in: "readings", query: RowQuery(filters: filters), page: PageRequest(limit: 50), now: now)
            .rows.map(\.id)
    }

    private func list(_ filter: RowFilter.Operator, _ column: String, _ values: [String?]) -> RowFilter {
        RowFilter(column: column, op: filter, values: values)
    }

    // MARK: Operators

    @Test("the list and day conditions are offered per type, never for JSON")
    func operators() {
        for type in [ColumnType.text, .number, .boolean, .datetime] {
            let ops = RowFilter.Operator.operators(for: type)
            #expect(ops.contains(.isAnyOf) && ops.contains(.isNoneOf), "\(type)")
        }
        #expect(RowFilter.Operator.operators(for: .json) == [.keyExists])
        #expect(RowFilter.Operator.operators(for: .datetime).contains(.today))
        #expect(RowFilter.Operator.operators(for: .datetime).contains(.last30Days))
        #expect(RowFilter.Operator.operators(for: .text).first == .equals, "the editor's default stays")
        #expect(RowFilter.Operator.isAnyOf.label == "is any of")
        #expect(RowFilter.Operator.isNoneOf.label == "is none of")
        #expect(RowFilter.Operator.today.label == "today")
        #expect(RowFilter.Operator.last30Days.label == "last 30 days")
        #expect(RowFilter.Operator.isAnyOf.valueCount == 0 && RowFilter.Operator.isAnyOf.takesValueList)
    }

    @Test("values sit beside value: equal filters stay equal, a different list differs")
    func hashable() {
        let id = UUID()
        let one = RowFilter(id: id, column: "room", op: .isAnyOf, values: ["a", nil])
        #expect(one == RowFilter(id: id, column: "room", op: .isAnyOf, values: ["a", nil]))
        #expect(one != RowFilter(id: id, column: "room", op: .isAnyOf, values: ["a"]))
        #expect(RowFilter(column: "room", op: .equals, value: "a").values.isEmpty)
    }

    // MARK: Text

    @Test("is any of: exact text, and (Empty) is NULL or empty text")
    func textAnyOf() async throws {
        let tables = try await makeReadings()
        #expect(try await ids(tables, [list(.isAnyOf, "room", ["attic", "garage"])]) == [1, 2, 4])
        #expect(try await ids(tables, [list(.isAnyOf, "room", ["Attic"])]) == [3])
        #expect(try await ids(tables, [list(.isAnyOf, "room", [nil])]) == [5, 6])
        #expect(try await ids(tables, [list(.isAnyOf, "room", ["garage", nil])]) == [2, 5, 6])
        #expect(try await ids(tables, [list(.isAnyOf, "room", [])]).isEmpty)
    }

    @Test("is none of keeps empty values unless (Empty) is listed (Excel's blanks)")
    func textNoneOf() async throws {
        let tables = try await makeReadings()
        #expect(try await ids(tables, [list(.isNoneOf, "room", ["attic"])]) == [2, 3, 5, 6])
        #expect(try await ids(tables, [list(.isNoneOf, "room", ["attic", nil])]) == [2, 3])
        #expect(try await ids(tables, [list(.isNoneOf, "room", [nil])]) == [1, 2, 3, 4])
        #expect(try await ids(tables, [list(.isNoneOf, "room", [])]) == [1, 2, 3, 4, 5, 6])
    }

    @Test("a value with SQL in it is bound, not spliced")
    func boundValues() async throws {
        let tables = try await makeReadings()
        #expect(try await ids(tables, [list(.isAnyOf, "room", ["attic') OR 1=1 --"])]).isEmpty)
        #expect(try await ids(tables, [list(.isNoneOf, "room", ["x' OR '1'='1"])]).count == 6)
    }

    // MARK: Numbers, booleans, dates

    @Test("numbers compare as numbers; none of keeps NULL")
    func numbers() async throws {
        let tables = try await makeReadings()
        #expect(try await ids(tables, [list(.isAnyOf, "temperature_c", ["12", "21.5"])]) == [1, 2, 4])
        #expect(try await ids(tables, [list(.isAnyOf, "temperature_c", ["12.0"])]) == [2, 4])
        #expect(try await ids(tables, [list(.isNoneOf, "temperature_c", ["12", "15", "2"])]) == [1, 3])
    }

    @Test("booleans: true / false keys; NULL is (Empty); another word is refused")
    func booleans() async throws {
        let tables = try await makeReadings()
        #expect(try await ids(tables, [list(.isAnyOf, "motion", ["true"])]) == [1, 4])
        #expect(try await ids(tables, [list(.isAnyOf, "motion", ["false", nil])]) == [2, 3, 5, 6])
        #expect(try await ids(tables, [list(.isNoneOf, "motion", ["true"])]) == [2, 3, 5, 6])
        await #expect(throws: RowQueryError.self) {
            try await ids(tables, [list(.isAnyOf, "motion", ["yes"])])
        }
    }

    /// `seen_at` of rows 1 to 4 (5 and 6 have none).
    private static let seenAt = [
        "2026-09-28T10:00:00.000Z", "2026-09-29T10:00:00.000Z", "2026-09-30T09:00:00.000Z", "2026-09-30T11:00:00.000Z",
    ]

    /// The local day of a stored timestamp in this process's time zone, which is SQLite's `'localtime'` too: the
    /// expectations follow whatever zone the test runs in (`TZ=Pacific/Auckland swift test` moves row 4 to 1 Oct).
    private static func localDay(_ stamp: String) -> String {
        RowListSQL.dayKey(of: StoreTimestamp.date(from: stamp) ?? Date(), timeZone: .current)
    }

    /// The ids among rows 1 to 4 whose local day is in `days`.
    private static func rows(on days: Set<String>) -> [Int64] {
        seenAt.indices.filter { days.contains(localDay(seenAt[$0])) }.map { Int64($0 + 1) }
    }

    @Test("dates match by local day; a key that is not a day is text the column holds, compared as written")
    func dates() async throws {
        let tables = try await makeReadings()
        let last = Self.localDay(Self.seenAt[2])
        let first = Self.localDay(Self.seenAt[0])
        #expect(try await ids(tables, [list(.isAnyOf, "seen_at", [last])]) == Self.rows(on: [last]))
        #expect(try await ids(tables, [list(.isAnyOf, "seen_at", [first, nil])]) == Self.rows(on: [first]) + [5, 6])
        let others = Self.rows(on: Set(Self.seenAt.map(Self.localDay)).subtracting([last]))
        #expect(try await ids(tables, [list(.isNoneOf, "seen_at", [last])]) == others + [5, 6])
        // No row holds these as text, so "any of" selects none and "none of" keeps every row (review F, finding 9).
        for text in ["2026-9-30", "yesterday", "2026-02-30"] {
            #expect(try await ids(tables, [list(.isAnyOf, "seen_at", [text])]).isEmpty, "\(text)")
            #expect(try await ids(tables, [list(.isNoneOf, "seen_at", [text])]) == [1, 2, 3, 4, 5, 6], "\(text)")
        }
    }

    @Test("today is the local day of now; last 30 days is a rolling span")
    func dayConditions() async throws {
        let tables = try await makeReadings()
        let today = RowListSQL.dayKey(of: now, timeZone: .current)
        #expect(try await ids(tables, [RowFilter(column: "seen_at", op: .today)]) == Self.rows(on: [today]))
        #expect(try await ids(tables, [RowFilter(column: "seen_at", op: .last30Days)]) == [1, 2, 3, 4])
        let later = try #require(StoreTimestamp.date(from: "2026-10-29T10:30:00.000Z"))
        let page = try await tables.rows(
            in: "readings", query: RowQuery(filters: [RowFilter(column: "seen_at", op: .last30Days)]),
            page: PageRequest(limit: 50), now: later
        )
        #expect(page.rows.map(\.id) == [3, 4], "30 days before 10-29 10:30 is 09-29 10:30, at any time of day")
    }

    @Test("a list longer than the cap is refused before SQL is built")
    func cap() async throws {
        let tables = try await makeReadings()
        let long = (0 ... RowListSQL.maxValues).map { String($0) }
        await #expect(throws: RowQueryError.tooManyValues(
            column: "room", count: RowListSQL.maxValues + 1, limit: RowListSQL.maxValues
        )) {
            try await ids(tables, [list(.isAnyOf, "room", long)])
        }
        #expect(try await ids(tables, [list(.isNoneOf, "room", Array(long.dropLast()))]).count == 6)
    }

    @Test("a list operator on a JSON column is refused")
    func jsonRefused() async throws {
        let tables = try await makeReadings()
        await #expect(throws: RowQueryError.self) {
            try await ids(tables, [list(.isAnyOf, "payload", ["x"])])
        }
    }

    // MARK: Value lists

    @Test("text values: counts, case-insensitive then exact order, (Empty) merges NULL and '' and comes last")
    func textList() async throws {
        let tables = try await makeReadings()
        let list = try await tables.distinctValues(in: "readings", column: "room", now: now)
        #expect(list.values == [
            DistinctValue(value: "Attic", count: 1), DistinctValue(value: "attic", count: 2),
            DistinctValue(value: "garage", count: 1), DistinctValue(value: nil, count: 2),
        ])
        #expect(list.distinctCount == 4 && !list.isCapped && list.rowCount == 6)
    }

    @Test("the list follows the other filters and the quick search (cross-filtering)")
    func crossFiltering() async throws {
        let tables = try await makeReadings()
        let moving = try await tables.distinctValues(
            in: "readings", column: "room", filters: [RowFilter(column: "motion", op: .isTrue)], now: now
        )
        #expect(moving.values == [DistinctValue(value: "attic", count: 2)])
        let searched = try await tables.distinctValues(in: "readings", column: "room", search: "garage", now: now)
        #expect(searched.values.map(\.value) == ["garage"])
        let none = try await tables.distinctValues(
            in: "readings", column: "room", filters: [list(.isAnyOf, "temperature_c", ["999"])], now: now
        )
        #expect(none.values.isEmpty && none.distinctCount == 0)
    }

    @Test("the value search narrows the list and finds (Empty) by its label")
    func valueSearch() async throws {
        let tables = try await makeReadings()
        let at = try await tables.distinctValues(in: "readings", column: "room", valueSearch: "AT", now: now)
        #expect(at.values.map(\.value) == ["Attic", "attic"])
        let empty = try await tables.distinctValues(in: "readings", column: "room", valueSearch: "empt", now: now)
        #expect(empty.values == [DistinctValue(value: nil, count: 2)])
        #expect(at.rowCount == 3 && empty.rowCount == 2)
    }

    @Test("the cap keeps the first values and reports how many there are")
    func listCap() async throws {
        let tables = try await makeReadings()
        let capped = try await tables.distinctValues(in: "readings", column: "room", limit: 2, now: now)
        #expect(capped.values.map(\.value) == ["Attic", "attic"])
        #expect(capped.distinctCount == 4 && capped.isCapped)
        #expect(capped.rowCount == 6, "the row count covers the values past the cap")
    }

    @Test("numbers order numerically, dates by day newest first, booleans false then true")
    func typedLists() async throws {
        let tables = try await makeReadings()
        let numbers = try await tables.distinctValues(in: "readings", column: "temperature_c", now: now)
        #expect(numbers.values.map(\.value) == ["2", "12", "15", "21.5", "30.25"])
        #expect(numbers.values.map(\.count) == [1, 2, 1, 1, 1])
        let days = try await tables.distinctValues(in: "readings", column: "seen_at", now: now)
        let local = Self.seenAt.map(Self.localDay)
        let expected = Set(local).sorted(by: >)
        #expect(days.values.map(\.value) == expected + [nil], "newest local day first")
        #expect(days.values.map(\.count) == expected.map { day in local.count { $0 == day } } + [2])
        let flags = try await tables.distinctValues(in: "readings", column: "motion", now: now)
        #expect(flags.values.map(\.value) == ["false", "true", nil])
    }

    @Test("a JSON or unknown column has no list")
    func refusedLists() async throws {
        let tables = try await makeReadings()
        await #expect(throws: RowQueryError.self) {
            try await tables.distinctValues(in: "readings", column: "payload")
        }
        await #expect(throws: RowQueryError.unknownColumn("nope\"; DROP TABLE x")) {
            try await tables.distinctValues(in: "readings", column: "nope\"; DROP TABLE x")
        }
    }

    @Test("a key read back from a list matches its own row (round trip)")
    func roundTrip() async throws {
        let tables = try await makeReadings()
        for column in ["room", "temperature_c", "motion", "seen_at"] {
            let list = try await tables.distinctValues(in: "readings", column: column, now: now)
            var total = 0
            for entry in list.values {
                let matched = try await ids(tables, [RowFilter(column: column, op: .isAnyOf, values: [entry.value])])
                #expect(matched.count == entry.count, "\(column) \(entry.value ?? "(Empty)")")
                total += matched.count
            }
            #expect(total == 6, "\(column)")
        }
    }

    @Test("number keys drop a zero fraction and keep a real one")
    func numberKeys() {
        #expect(RowListSQL.numberKey(12) == "12")
        #expect(RowListSQL.numberKey(-3) == "-3")
        #expect(RowListSQL.numberKey(21.5) == "21.5")
        #expect(RowListSQL.numberKey(1e20) == "1e+20")
        #expect(RowListSQL.dayKey(of: now, timeZone: .gmt) == "2026-09-30")
        #expect(RowListSQL.isDayKey("2026-09-30") && !RowListSQL.isDayKey("2026-09-30T00:00:00Z"))
    }
}
