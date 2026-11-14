import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Synchronization
import Testing

/// The value list's Swift functions run once per distinct value, not once per row (D-106): the list groups first
/// and searches the grouped keys. Counted on a plain queue whose `sereno_lower` / `sereno_number_key` are counting
/// copies of FlowStore's, and `probe_cell(x)` counts how often the column itself is read. A parity test runs the
/// list query as it was written before (search as a `HAVING`, numbers keyed per row) next to today's over edge
/// values and every search, and wants the same rows.
@Suite("Value list call counts (D-106)")
struct ValueListCallCountTests {
    private final class Counters: Sendable {
        private let counts = Mutex([String: Int]())

        func bump(_ name: String) {
            counts.withLock { $0[name, default: 0] += 1 }
        }

        func reset() {
            counts.withLock { $0 = [:] }
        }

        subscript(_ name: String) -> Int {
            counts.withLock { $0[name] ?? 0 }
        }
    }

    private static let days = 31
    private static let rowsPerDay = 100
    private static let britain = DayLabelFormat(locale: Locale(identifier: "en_GB"))
    private static let start = StoreTimestamp.date(from: "2026-10-07T12:00:00.000Z") ?? Date()

    /// `t(at, word, n)`: `days` × `rowsPerDay` rows, one instant per block of rows a day apart (so 31 distinct local
    /// days in any zone), 25 words, 40 numbers.
    private static func queue(_ counters: Counters) throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try queue.write { db in
            RowListSQL.Functions.register(in: db)
            db.add(function: DatabaseFunction("probe_cell", argumentCount: 1, pure: true) { values in
                counters.bump("cell")
                return values[0]
            })
            db.add(function: DatabaseFunction(RowListSQL.Functions.lower, argumentCount: 1, pure: true) { values in
                counters.bump("lower")
                guard case let .string(text) = values[0].storage else { return nil }
                return text.lowercased()
            })
            db.add(function: DatabaseFunction(RowListSQL.Functions.numberKey, argumentCount: 1, pure: true) { values in
                counters.bump("number")
                return switch values[0].storage {
                case .null: nil
                case let .int64(integer): RowListSQL.integerKey(integer)
                case let .double(number): RowListSQL.numberKey(number)
                case let .string(text): RowListSQL.numberKey(text: text)
                case let .blob(data): RowListSQL.numberKey(text: data.base64EncodedString())
                }
            })
            try db.execute(sql: "CREATE TABLE t (at TEXT, word TEXT, n REAL)")
            let start = Self.start
            for index in 0 ..< days * rowsPerDay {
                try db.execute(
                    sql: "INSERT INTO t VALUES (?, ?, ?)",
                    arguments: [
                        StoreTimestamp.string(from: start.addingTimeInterval(Double(index / rowsPerDay) * 86400)),
                        "word\(index % 25)", Double(index % 40),
                    ]
                )
            }
        }
        return queue
    }

    private static func fetch(_ fragment: RowListSQL.Fragment, in queue: DatabaseQueue) throws -> [Row] {
        try queue.read { db in
            try Row.fetchAll(
                db, sql: fragment.sql, arguments: StatementArguments(fragment.arguments.map(\.databaseValue))
            )
        }
    }

    private static func list(
        _ column: String, _ type: ColumnType, search: String, in queue: DatabaseQueue
    ) throws -> [Row] {
        try fetch(
            RowListSQL.distinctSQL(
                expression: "probe_cell(\(column))", type: type, source: ("FROM t", []), valueSearch: search,
                limit: 200, dayLabels: britain
            ),
            in: queue
        )
    }

    @Test("a searched day list folds each day's key and label once, not once per row")
    func searchedDays() throws {
        let counters = Counters()
        let queue = try Self.queue(counters)
        let rows = try Self.list("at", .datetime, search: "nov", in: queue)
        // The November days of this zone (1 to 6 Nov, or to 7 Nov east of +12 h).
        let november = Set((0 ..< Self.days).map { day in
            RowListSQL.dayKey(of: Self.start.addingTimeInterval(Double(day) * 86400))
        }.filter { $0.hasPrefix("2026-11") })
        #expect(rows.count == november.count)
        // One fold of the key and one of the label per distinct day (3,100 rows held 31 days).
        #expect(counters["lower"] <= 2 * Self.days, "sereno_lower ran \(counters["lower"]) times")
        // The column is read a fixed few times per row to build its key (it was about 25 before).
        #expect(counters["cell"] <= 4 * Self.days * Self.rowsPerDay, "the column was read \(counters["cell"]) times")
    }

    @Test("a searched text list folds each distinct value once")
    func searchedText() throws {
        let counters = Counters()
        let queue = try Self.queue(counters)
        let rows = try Self.list("word", .text, search: "WORD1", in: queue)
        #expect(rows.count == 11) // word1, word10 to word19
        #expect(counters["lower"] <= 25, "sereno_lower ran \(counters["lower"]) times")
    }

    @Test("a number list keys each distinct stored value once, searched or not")
    func numbers() throws {
        let counters = Counters()
        let queue = try Self.queue(counters)
        #expect(try Self.list("n", .number, search: "", in: queue).count == 40)
        #expect(counters["number"] <= 40, "sereno_number_key ran \(counters["number"]) times")
        counters.reset()
        #expect(try Self.list("n", .number, search: "1", in: queue).count == 13) // 1, 10 to 19, 21, 31
        #expect(counters["number"] <= 40 && counters["lower"] <= 40)
    }

    // MARK: Parity with the query as it was

    /// The list query before it grouped first (main 61323bd): the search as a `HAVING`, a number keyed per row;
    /// days named the British way.
    private static func previousSQL(
        expression: String, type: ColumnType, source: RowListSQL.Fragment, valueSearch: String, limit: Int
    ) -> RowListSQL.Fragment {
        let key = switch type {
        case .datetime: RowListSQL.dayListKeySQL(expression)
        case .boolean:
            "CASE WHEN \(expression) IS NULL OR \(expression) = '' THEN NULL"
                + " WHEN \(expression) THEN 'true' ELSE 'false' END"
        case .number: "\(RowListSQL.Functions.numberKey)(NULLIF(\(expression), ''))"
        default: "NULLIF(\(expression), '')"
        }
        var sql = "SELECT k, COUNT(*) AS n, COUNT(*) OVER () AS total, SUM(COUNT(*)) OVER () AS rows"
            + " FROM (SELECT \(key) AS k, \(expression) AS v \(source.sql)) GROUP BY k"
        var arguments = source.arguments
        let term = valueSearch.trimmingCharacters(in: .whitespaces).lowercased()
        if !term.isEmpty {
            let lower = RowListSQL.Functions.lower
            sql += " HAVING ((k IS NULL AND ? = 1) OR instr(\(lower)(CAST(k AS TEXT)), ?) > 0"
            let findsEmpty = RowListSQL.emptyLabel.lowercased().unicodeScalars.contains(term.unicodeScalars)
            arguments += [.number(findsEmpty ? 1 : 0), .text(term)]
            if type == .datetime {
                let label = britain.sql(key: "k")
                sql += " OR instr(\(lower)(\(label.sql)), ?) > 0"
                arguments += label.arguments + [.text(term)]
            }
            sql += ")"
        }
        let order = switch type {
        case .text, .json: "k IS NULL, lower(k), k"
        case .datetime: "k IS NULL, k DESC"
        case .number: "k IS NULL, MIN(v), k"
        case .boolean: "k IS NULL, k"
        }
        sql += " ORDER BY \(order) LIMIT \(limit)"
        return (sql, arguments)
    }

    /// Edge cells in a column of each affinity the app declares (`t` TEXT for text and dates, `r` REAL for numbers,
    /// `i` INTEGER for booleans, the coercions a user table applies) and in one without (`x`, every storage class
    /// side by side), and a filter column `f`.
    private static func edgeQueue() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        let cells: [DatabaseValue] = [
            .null, "".databaseValue, 12.databaseValue, 12.0.databaseValue, "12".databaseValue, "12.0".databaseValue,
            (-0.0).databaseValue, 0.databaseValue, 1.databaseValue, 1.5.databaseValue, "1.5".databaseValue,
            Int64(9_007_199_254_740_993).databaseValue, Int64(9_007_199_254_740_992).databaseValue,
            9_007_199_254_740_992.0.databaseValue, 1e16.databaseValue, Int64(1_000_000_000_000_000).databaseValue,
            "abc".databaseValue, "ABC".databaseValue, "Éclair".databaseValue, "éclair".databaseValue,
            "(empty)".databaseValue, "true".databaseValue, "false".databaseValue,
            "2026-11-06T01:00:00.000Z".databaseValue, "2026-11-06T23:30:00.000Z".databaseValue,
            "2026-11-01T05:00:00.000Z".databaseValue, "2026-10-31T23:59:59.999Z".databaseValue,
            "2026-11-06".databaseValue, "not a date".databaseValue, "Nov".databaseValue, Data([1, 2]).databaseValue,
        ]
        try queue.write { db in
            RowListSQL.Functions.register(in: db)
            try db.execute(sql: "CREATE TABLE e (t TEXT, r REAL, i INTEGER, x, f INTEGER)")
            for (index, cell) in cells.enumerated() {
                for copy in 0 ..< index % 4 + 1 {
                    try db.execute(
                        sql: "INSERT INTO e VALUES (?, ?, ?, ?, ?)", arguments: [
                            cell,
                            cell,
                            cell,
                            cell,
                            (index + copy) % 3,
                        ]
                    )
                }
            }
        }
        return queue
    }

    /// Text and dates are listed only over TEXT columns, where every cell is text (or NULL): a text column holding
    /// numbers side by side (`12` and `12.0` in one group) is searched by its group's key now, where the query
    /// before searched each row (SQLite had moved its `HAVING` into the scan); no app column holds such cells.
    @Test(
        "every type, search, filter and cap lists the same rows as the query before it grouped first",
        arguments: [
            (ColumnType.text, "t"), (.datetime, "t"), (.number, "r"), (.number, "x"), (.boolean, "i"), (.boolean, "x"),
        ]
    )
    func parity(type: ColumnType, column: String) throws {
        let queue = try Self.edgeQueue()
        let searches = ["", "1", "12", "2", ".", "e", "É", "abc", "(", "empty", "nov", "fri", "sat 1", "2026", "true"]
        let sources: [RowListSQL.Fragment] = [("FROM e", []), ("FROM e WHERE f <> ?", [.integer(1)])]
        for search in searches {
            for source in sources {
                for limit in [200, 3] {
                    let now = RowListSQL.distinctSQL(
                        expression: column, type: type, source: source, valueSearch: search, limit: limit,
                        dayLabels: Self.britain
                    )
                    let before = Self.previousSQL(
                        expression: column, type: type, source: source, valueSearch: search, limit: limit
                    )
                    let got = try Self.fetch(now, in: queue).map { Array($0.databaseValues) }
                    let want = try Self.fetch(before, in: queue).map { Array($0.databaseValues) }
                    #expect(got == want, "\(type) \(column) search \"\(search)\" \(source.sql) limit \(limit)")
                }
            }
        }
    }
}
