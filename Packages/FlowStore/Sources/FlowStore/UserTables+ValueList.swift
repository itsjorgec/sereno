// UserTables+ValueList — the value checklists of the header menus (D-106): the "is any of" / "is none of" and
// "today" / "last 30 days" conditions as SQL, and the distinct values of one column with their row counts under the
// table's other filters. `RowListSQL` is the one place this SQL is written: user tables use it here, and FlowUI's
// built-in Device events table (`BuiltInTable`) uses it over its view through query mode's read-only path, so the
// two cannot drift. Only identifiers checked by the caller and fixed keywords are spliced into the text; every value
// travels as a bound parameter.

import FlowEngine
import Foundation
import GRDB

/// One entry of a column's value list: a key (`nil` = "(Empty)") and how many rows hold it.
public struct DistinctValue: Sendable, Hashable {
    public let value: String?
    public let count: Int

    public init(value: String?, count: Int) {
        self.value = value
        self.count = count
    }
}

/// A column's value list, at most `limit` entries, in the column's list order.
public struct DistinctValues: Sendable, Hashable {
    public let values: [DistinctValue]
    /// How many distinct values (the empty entry counts as one) match, before the cap.
    public let distinctCount: Int
    /// How many rows hold one of the matching values, before the cap ("Select all  37,701").
    public let rowCount: Int

    /// More values matched than the list holds.
    public var isCapped: Bool {
        distinctCount > values.count
    }

    public init(values: [DistinctValue], distinctCount: Int, rowCount: Int) {
        self.values = values
        self.distinctCount = distinctCount
        self.rowCount = rowCount
    }
}

/// The SQL of the value-list conditions and of the value lists, over a column expression the caller vouches for.
public enum RowListSQL {
    /// The longest "is any of" / "is none of" list a filter may carry (``RowQueryError/tooManyValues``).
    public static let maxValues = 1000
    /// How many values a list shows (D-106: "Showing 200 of N values").
    public static let listLimit = 200

    /// SQL text with `?` placeholders and the values bound to them, in order.
    public typealias Fragment = (sql: String, arguments: [QueryArgument])

    // MARK: Conditions

    /// "is any of", "is none of", "today", "last 30 days" or "on" (From / To) over `expression` (a quoted column or a
    /// fixed view expression).
    ///
    /// Empty is what "is empty" means for text, for every type: NULL or `''`. "is none of" keeps the rows whose value
    /// is empty unless "(Empty)" (`nil`) is in the list, as Excel keeps blanks unless "(Blanks)" is unticked; without
    /// that a NULL would drop out of every "none of" filter, since `NULL NOT IN (…)` is not true. An empty "any of"
    /// list matches nothing, an empty "none of" list everything. Numbers compare as numbers (`10` matches `10.0`),
    /// booleans as 1 / 0, dates by their local day (``dayKeySQL(_:)``). "last 30 days" is a rolling span, `>= now -
    /// 30 d` with no upper bound, the rule of "last 24 h" and "last 7 d".
    public static func condition(
        _ filter: RowFilter, expression: String, type: ColumnType, column: String, now: Date
    ) throws -> Fragment {
        switch filter.op {
        case .today:
            // The local day of `now`, computed by SQLite from the bound instant with the same rule as each row's.
            // The raw-text range only lets an index on the column narrow the scan; the day test decides.
            (
                "(\(expression) >= ? AND \(expression) < ? AND \(dayKeySQL(expression)) = date(?, 'localtime'))",
                [
                    .text(utcDayKey(of: now.addingTimeInterval(-dayMargin * 86400))),
                    .text(utcDayKey(of: now.addingTimeInterval((dayMargin + 1) * 86400))),
                    .text(StoreTimestamp.string(from: now)),
                ]
            )
        case .last30Days:
            ("\(expression) >= ?", [.text(StoreTimestamp.string(from: now.addingTimeInterval(-30 * 86400)))])
        case .onDays:
            try daysCondition(filter, expression: expression, column: column)
        default:
            try listCondition(filter, expression: expression, type: type, column: column)
        }
    }

    /// "on" From / To: whole local days, both ends included, either end open; ends given in either order (as
    /// "between"). A raw-text range around the days lets an index narrow the scan; the day test decides.
    private static func daysCondition(_ filter: RowFilter, expression: String, column: String) throws -> Fragment {
        guard let (from, to) = try dayBounds(filter, column: column) else {
            throw RowQueryError.invalidValue(column: column, value: "", expected: "a day (2026-09-30)")
        }
        var parts: [String] = []
        var arguments: [QueryArgument] = []
        if let from {
            parts += ["\(expression) >= ?", "\(dayKeySQL(expression)) >= ?"]
            arguments += [.text(day(from, plus: -Int(dayMargin))), .text(from)]
        }
        if let to {
            parts += ["\(expression) < ?", "\(dayKeySQL(expression)) <= ?"]
            arguments += [.text(day(to, plus: Int(dayMargin) + 1)), .text(to)]
        }
        return ("(" + parts.joined(separator: " AND ") + ")", arguments)
    }

    /// The two ends of an "on" filter as day keys, ordered (`nil` = open), or `nil` when both are empty. A value that
    /// is not a day (`yyyy-MM-dd`) is refused.
    public static func dayBounds(_ filter: RowFilter, column: String) throws -> (from: String?, to: String?)? {
        let ends = try [filter.value, filter.secondValue].map { text -> String? in
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            guard isDayKey(trimmed) else {
                throw RowQueryError.invalidValue(column: column, value: trimmed, expected: "a day (2026-09-30)")
            }
            return trimmed
        }
        switch (ends[0], ends[1]) {
        case (nil, nil): return nil
        case let (first?, second?): return (min(first, second), max(first, second))
        case let (first, second): return (first, second)
        }
    }

    /// How many days the raw-text index ranges reach past a local day: a row's written day is within two days of
    /// its local day (offsets reach ±14 h), so four leaves room.
    private static let dayMargin: TimeInterval = 4

    /// One value of "before", "after" or "between" on a date column: a bare date (`2026-11-06`) is that local
    /// day, anything else that reads as a timestamp is an instant (stored text, UTC).
    public enum DateBound: Sendable, Hashable {
        case day(String)
        case instant(String)
    }

    public static func dateBound(_ text: String, column: String) throws -> DateBound {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if isDayKey(trimmed) {
            return .day(trimmed)
        }
        guard let stamp = TypeInference.timestamp(from: trimmed) else {
            throw RowQueryError.invalidValue(column: column, value: text, expected: "a date (2026-09-30 or ISO-8601)")
        }
        return .instant(stamp)
    }

    /// The two ends of a "between" on a date column, earlier first. The ends stay in the order typed unless the
    /// first lies wholly after the second, judged by what each end covers: a bare date is its whole local day in
    /// `timeZone` (the zone SQLite's `'localtime'` uses in the app), a timestamp one instant. So "between
    /// 2026-11-06T10:00Z and 2026-11-06" is 10:00 to the end of that day, and the two ends given the other way
    /// round are the start of that day to 10:00; two days or two instants are ordered as before.
    public static func dateBounds(
        _ filter: RowFilter, column: String, timeZone: TimeZone = .current
    ) throws -> (DateBound, DateBound) {
        let first = try dateBound(filter.value, column: column)
        let second = try dateBound(filter.secondValue, column: column)
        /// The local day of an instant end (stored text, so it always reads back).
        func day(_ stamp: String) -> String {
            StoreTimestamp.date(from: stamp).map { dayKey(of: $0, timeZone: timeZone) } ?? stamp
        }
        let reversed = switch (first, second) {
        case let (.day(start), .day(end)): start > end
        case let (.instant(start), .instant(end)): start > end
        // A day starts after an instant only when the instant's own local day is earlier.
        case let (.day(start), .instant(end)): day(end) < start
        // An instant lies after a day only when its own local day is later.
        case let (.instant(start), .day(end)): day(start) > end
        }
        return reversed ? (second, first) : (first, second)
    }

    /// "before", "after" and "between" on a date column. A bare date is a whole local day, by the same two
    /// conditions as "on" (a ±4-day range over the raw text that an index can use, then the local day):
    /// "before D" is earlier than local day D, "after D" later than local day D, "between A and B" from the start of
    /// local day A to the end of local day B. A timestamp keeps its meaning as an instant (`<`, `>`, `BETWEEN`).
    public static func dateCondition(_ filter: RowFilter, expression: String, column: String) throws -> Fragment {
        let key = dayKeySQL(expression)
        let margin = Int(dayMargin)
        switch filter.op {
        case .before, .after:
            let isBefore = filter.op == .before
            switch try dateBound(filter.value, column: column) {
            case let .instant(stamp):
                return ("\(expression) \(isBefore ? "<" : ">") ?", [.text(stamp)])
            case let .day(day) where isBefore:
                return ("(\(expression) < ? AND \(key) < ?)", [.text(Self.day(day, plus: margin)), .text(day)])
            case let .day(day):
                return ("(\(expression) >= ? AND \(key) > ?)", [.text(Self.day(day, plus: -margin)), .text(day)])
            }
        default:
            let (low, high) = try dateBounds(filter, column: column)
            if case let .instant(start) = low, case let .instant(end) = high {
                return ("\(expression) BETWEEN ? AND ?", [.text(start), .text(end)])
            }
            let lower: Fragment = switch low {
            case let .instant(stamp): ("\(expression) >= ?", [.text(stamp)])
            case let .day(day):
                ("\(expression) >= ? AND \(key) >= ?", [.text(Self.day(day, plus: -margin)), .text(day)])
            }
            let upper: Fragment = switch high {
            case let .instant(stamp): ("\(expression) <= ?", [.text(stamp)])
            case let .day(day):
                ("\(expression) < ? AND \(key) <= ?", [.text(Self.day(day, plus: margin + 1)), .text(day)])
            }
            return ("(\(lower.sql) AND \(upper.sql))", lower.arguments + upper.arguments)
        }
    }

    private static func listCondition(
        _ filter: RowFilter, expression: String, type: ColumnType, column: String
    ) throws -> Fragment {
        guard filter.values.count <= maxValues else {
            throw RowQueryError.tooManyValues(column: column, count: filter.values.count, limit: maxValues)
        }
        // An empty text entry is the "(Empty)" entry too (the lists never produce one; a hand-made filter might).
        let present = try filter.values.compactMap(\.self).filter { !$0.isEmpty }
            .map { try argument($0, type: type, column: column) }
        let hasEmpty = filter.values.contains { $0 == nil || $0 == "" }
        let marks = Array(repeating: "?", count: present.count).joined(separator: ", ")
        let compared = type == .datetime ? dayListKeySQL(expression) : expression
        let isEmpty = "(\(expression) IS NULL OR \(expression) = '')"
        if filter.op == .isAnyOf {
            var parts: [String] = []
            if !present.isEmpty {
                parts.append("\(compared) IN (\(marks))")
            }
            if hasEmpty {
                parts.append(isEmpty)
            }
            return parts.isEmpty ? ("0", []) : ("(" + parts.joined(separator: " OR ") + ")", present)
        }
        // "is none of"
        let notIn = present.isEmpty ? nil : "\(compared) NOT IN (\(marks))"
        if hasEmpty {
            let kept = ["\(expression) IS NOT NULL", "\(expression) <> ''"] + (notIn.map { [$0] } ?? [])
            return ("(" + kept.joined(separator: " AND ") + ")", present)
        }
        guard let notIn else { return ("1", []) }
        return ("(\(expression) IS NULL OR \(expression) = '' OR \(notIn))", present)
    }

    /// One list entry as the value bound for its type; a value its type cannot hold is refused.
    private static func argument(_ key: String, type: ColumnType, column: String) throws -> QueryArgument {
        switch type {
        case .number:
            // An integer key binds as an integer, so one past 2^53 selects its own row and not its rounded
            // neighbour; a number column can also hold text a key reads back as written (a stray string in a REAL
            // column).
            let trimmed = key.trimmingCharacters(in: .whitespaces)
            if let integer = Int64(trimmed) {
                return .integer(integer)
            }
            if let number = Double(trimmed), number.isFinite {
                return .number(number)
            }
            return .text(key)
        case .boolean:
            switch key {
            case "true": return .number(1)
            case "false": return .number(0)
            default: throw RowQueryError.invalidValue(column: column, value: key, expected: "true or false")
            }
        case .datetime:
            // A day key, or text the column holds that is not a date: the list shows that as written
            // (`dayListKeySQL`), and the condition compares the same key, so ticking it selects its rows.
            return .text(key)
        case .text, .json:
            return .text(key)
        }
    }

    // MARK: Keys

    /// The list key of a number: integral values without a fraction (`12`), others in Swift's shortest form.
    public static func numberKey(_ number: Double) -> String {
        if number.rounded() == number, abs(number) < 1e15 {
            return String(Int64(number))
        }
        return "\(number)"
    }

    /// The list key of an integer: as `numberKey` when a `Double` holds it exactly (so `12` and `12.0` are one
    /// entry), otherwise its exact digits (`9007199254740993`, which a `Double` would round).
    public static func integerKey(_ integer: Int64) -> String {
        let number = Double(integer)
        guard number.rounded() == number, number.magnitude < 0x1p63, Int64(number) == integer else {
            return String(integer)
        }
        return numberKey(number)
    }

    /// The list key of text in a number column: an integer or a number as their keys, anything else as written.
    public static func numberKey(text: String) -> String {
        if let integer = Int64(text) {
            return integerKey(integer)
        }
        if let number = Double(text), number.isFinite {
            return numberKey(number)
        }
        return text
    }

    /// `yyyy-MM-dd`, a real calendar day.
    public static func isDayKey(_ text: String) -> Bool {
        guard text.count == 10 else { return false }
        let style = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        // The parser rolls 2026-02-30 over to March; a real day formats back to itself.
        guard let date = try? style.parse(text) else { return false }
        return style.format(date) == text
    }

    // MARK: Days

    // Every day notion of the header menus is the user's LOCAL day (D-106): "today", the date checklist's keys,
    // "is any of" / "is none of" on a date column and "on" From / To. Timestamps stay stored in UTC; only the cut is
    // local. SQL cuts with SQLite's `'localtime'` modifier, which converts each row with the offset in force at that
    // row's own instant (the process's time zone, the same one `TimeZone.current` reads), so a day before and a day
    // after a daylight-saving change are both cut right; a fixed offset would put an hour of rows on the wrong day
    // for every day on the other side of the change. Swift (the in-memory tables, the "today" key of the menus) cuts
    // with a `TimeZone` parameter that defaults to `.current`; tests pass a fixed zone. The older conditions
    // ("before", "after", "between", "last 24 h", "last 7 d") keep their meaning: instants, a bare date being
    // midnight UTC.

    /// The local day of a stored timestamp in SQL: `yyyy-MM-dd`, NULL for NULL or text SQLite cannot read as a date.
    public static func dayKeySQL(_ expression: String) -> String {
        "date(\(expression), 'localtime')"
    }

    /// A date column's checklist key in SQL: its local day; NULL for empty; text that is not a date as written.
    static func dayListKeySQL(_ expression: String) -> String {
        "CASE WHEN \(expression) IS NULL OR \(expression) = '' THEN NULL"
            + " ELSE COALESCE(\(dayKeySQL(expression)), \(expression)) END"
    }

    /// The local day key of `date` in `timeZone` (`2026-11-06`).
    public static func dayKey(of date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 1, parts.day ?? 1)
    }

    /// The UTC day of `date` (only for the raw-text index ranges, which compare stored UTC text).
    static func utcDayKey(of date: Date) -> String {
        String(StoreTimestamp.string(from: date).prefix(10))
    }

    /// The day key `days` after `key` (calendar days; negative goes back).
    public static func day(_ key: String, plus days: Int) -> String {
        let style = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        guard let date = try? style.parse(key) else { return key }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(byAdding: .day, value: days, to: date).map(style.format) ?? key
    }

    /// A value read back from a list query as its key; `nil` for the empty entry.
    public static func key(from value: JSONValue, type: ColumnType) -> String? {
        switch value {
        case .null: return nil
        case let .bool(flag): return flag ? "true" : "false"
        case let .number(number):
            if type == .boolean {
                return number != 0 ? "true" : "false"
            }
            return numberKey(number)
        case let .string(text):
            guard !text.isEmpty else { return nil }
            return type == .number ? numberKey(text: text) : text
        case .array, .object:
            // Only query mode's path decodes a JSON-looking cell (the Device events value and previous columns,
            // which hold `JSONValue.description`, PRD §9.1). That text is the stored text again, byte for byte: keys
            // sorted, nothing escaped that the store does not escape. A re-encoding by `JSONEncoder` was not.
            return value.description
        }
    }

    // MARK: Value lists

    /// The list's grouped query over `source` (`FROM … WHERE …`, its own arguments first):
    /// `SELECT k, n, COUNT(*) OVER () AS total, SUM(n) OVER () AS rows FROM (… GROUP BY k) WHERE <search> ORDER BY …
    /// LIMIT limit` (the window sums run over every matching group, before the limit). `k` is the
    /// value's key expression (empty text and NULL are one entry; a date is its local day); `valueSearch` keeps the
    /// keys containing it (case-insensitive in Unicode, `sereno_lower`, as the quick search), and "(Empty)" when its
    /// label does; a day also when the label the checklist shows for it does ("Fri 6 Nov", `dayLabels`). Text orders
    /// case-insensitively (ASCII, SQLite's `lower`) then exactly, numbers and booleans ascending, dates newest first;
    /// "(Empty)" is last.
    public static func distinctSQL(
        expression: String, type: ColumnType, source: Fragment, valueSearch: String, limit: Int,
        dayLabels: DayLabelFormat = .current
    ) -> Fragment {
        // Numbers are keyed per distinct stored value, not per row: the rows are first grouped by what they hold
        // (`v`, with `c` rows each), and values SQLite groups as equal (`12` and `12.0`, the same text) have the same
        // key, `''` and NULL both NULL. Every other key is computed per row, over the column itself.
        let (value, rows, count) = type == .number
            ? (
                "v",
                "FROM (SELECT v, COUNT(*) AS c FROM (SELECT \(expression) AS v \(source.sql)) GROUP BY v)",
                "SUM(c)"
            )
            : (expression, source.sql, "COUNT(*)")
        let key = switch type {
        case .datetime: dayListKeySQL(value)
        // Booleans list, order and search as the words their keys are, not as the stored 1 / 0.
        case .boolean:
            "CASE WHEN \(value) IS NULL OR \(value) = '' THEN NULL WHEN \(value) THEN 'true' ELSE 'false' END"
        // Numbers list as their keys, computed by the same Swift as every other key (`numberKey`): the value search
        // then reads the label the menu shows ("12", "1e+16"), and an integer past 2^53 keeps its digits; the
        // group's smallest value orders it (`m`).
        case .number: "\(Functions.numberKey)(NULLIF(\(value), ''))"
        default: "NULLIF(\(value), '')"
        }
        // Group first, search after: the search reads only the grouped keys, so `sereno_lower` and a day's label run
        // once per distinct value. As a `HAVING` on the grouped query, SQLite moved the search into the row scan
        // (it names only the grouped column) and spliced the key expression into it, so a day's label rebuilt the
        // key about twenty times per ROW. `LIMIT -1` keeps the grouped subquery whole (SQLite pushes no condition
        // into a subquery with a LIMIT); the window sums then run over the matching groups, as before.
        let smallest = type == .number ? ", MIN(v) AS m" : ""
        let grouped = "SELECT k, \(count) AS n\(smallest) FROM (SELECT \(key) AS k\(type == .number ? ", v, c" : "")"
            + " \(rows)) GROUP BY k LIMIT -1"
        var sql = "SELECT k, n, COUNT(*) OVER () AS total, SUM(n) OVER () AS rows FROM (\(grouped))"
        var arguments = source.arguments
        // Unicode case folding on both sides, as the quick search: `sereno_lower` is Swift's `lowercased()`, the
        // term is lowercased by the same, and the in-memory lists fold the same way, so "é" finds "É" everywhere.
        let term = valueSearch.trimmingCharacters(in: .whitespaces).lowercased()
        if !term.isEmpty {
            let lower = Functions.lower
            sql += " WHERE ((k IS NULL AND ? = 1) OR instr(\(lower)(CAST(k AS TEXT)), ?) > 0"
            // "(Empty)" is matched as SQLite's `instr` matches, by Unicode scalars.
            let findsEmpty = emptyLabel.lowercased().unicodeScalars.contains(term.unicodeScalars)
            arguments += [.number(findsEmpty ? 1 : 0), .text(term)]
            if type == .datetime {
                let label = dayLabels.sql(key: "k")
                sql += " OR instr(\(lower)(\(label.sql)), ?) > 0"
                arguments += label.arguments + [.text(term)]
            }
            sql += ")"
        }
        let order = switch type {
        case .text, .json: "k IS NULL, lower(k), k"
        case .datetime: "k IS NULL, k DESC"
        // A number's key is text; its group's value orders it (numbers before stray text, as SQLite orders).
        case .number: "k IS NULL, m, k"
        case .boolean: "k IS NULL, k"
        }
        sql += " ORDER BY \(order) LIMIT \(min(max(1, limit), maxValues))"
        return (sql, arguments)
    }

    /// The list from the rows of ``distinctSQL(expression:type:source:valueSearch:limit:)`` (`k`, `n`, `total`,
    /// `rows`).
    public static func values(from rows: [[JSONValue]], type: ColumnType) -> DistinctValues {
        let values = rows.map { row in
            DistinctValue(value: key(from: row[0], type: type), count: row[1].intValue ?? 0)
        }
        return DistinctValues(
            values: values, distinctCount: rows.first?[2].intValue ?? 0, rowCount: rows.first?[3].intValue ?? 0
        )
    }

    /// The SQL functions FlowStore registers on every connection it opens (`AppDatabase.makeConfiguration`). Both
    /// are pure Swift over one value, so SQL and Swift cannot disagree; a user's query may call them too (they read
    /// nothing and write nothing).
    public enum Functions {
        /// `sereno_number_key(x)`: a number column's list key (`RowListSQL.numberKey`, `integerKey`), NULL for NULL.
        public static let numberKey = "sereno_number_key"
        /// `sereno_lower(x)`: Swift's `lowercased()` of text (Unicode, as the in-memory tables' quick search folds);
        /// NULL for anything that is not text, so callers cast to TEXT first. The quick search uses it; SQLite's own
        /// `lower` folds ASCII only.
        public static let lower = "sereno_lower"

        static let all: [DatabaseFunction] = [
            DatabaseFunction(numberKey, argumentCount: 1, pure: true) { values in
                switch values[0].storage {
                case .null: nil
                case let .int64(integer): RowListSQL.integerKey(integer)
                case let .double(number): RowListSQL.numberKey(number)
                case let .string(text): RowListSQL.numberKey(text: text)
                case let .blob(data): RowListSQL.numberKey(text: data.base64EncodedString())
                }
            },
            DatabaseFunction(lower, argumentCount: 1, pure: true) { values in
                switch values[0].storage {
                case let .string(text): text.lowercased()
                default: nil
                }
            },
        ]

        /// Adds every function to `db` (a connection being opened).
        static func register(in db: Database) {
            for function in all {
                db.add(function: function)
            }
        }
    }

    /// What the checklist calls the empty entry; the value search finds it by this label.
    public static let emptyLabel = "(Empty)"
}

/// How a date checklist names a day ("Fri, Nov 6, 2026" in the US, "Fri 6 Nov 2026" in Britain): the user locale's
/// pattern for weekday, day, abbreviated month and year, rendered by this type both in Swift (the label the
/// checklist shows) and in SQL (so the value search finds a day by what is shown: "nov", "Fri 6"). The two
/// renderers share one parsed pattern and one set of names, so they cannot disagree. A pattern part this type does
/// not know falls back to the British order.
public struct DayLabelFormat: Sendable, Hashable {
    /// A date field the format renders.
    enum Field: Sendable, Hashable {
        case weekday, weekdayWide, day, dayPadded, month, monthPadded, monthShort, monthWide, year, yearShort
    }

    enum Part: Sendable, Hashable {
        case literal(String)
        case field(Field)
    }

    let parts: [Part]
    /// Sunday first, as `strftime('%w')` counts.
    let weekdays: [String]
    let weekdaysWide: [String]
    let months: [String]
    let monthsWide: [String]

    /// The format of the user's current locale.
    public static var current: DayLabelFormat {
        DayLabelFormat(locale: .current)
    }

    public init(locale: Locale) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        weekdays = calendar.shortWeekdaySymbols
        weekdaysWide = calendar.weekdaySymbols
        months = calendar.shortMonthSymbols
        monthsWide = calendar.monthSymbols
        let pattern = DateFormatter.dateFormat(fromTemplate: "EEEdMMMy", options: 0, locale: locale) ?? ""
        parts = Self.parse(pattern) ?? Self.parse("EEE d MMM y") ?? []
    }

    /// The label of a day key, or `nil` when `key` is not a day.
    public func label(forDayKey key: String) -> String? {
        guard RowListSQL.isDayKey(key), let year = Int(key.prefix(4)),
              let month = Int(key.dropFirst(5).prefix(2)), let day = Int(key.suffix(2))
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let weekday = calendar.component(.weekday, from: date) - 1
        let fields: [Field: String] = [
            .weekday: weekdays[weekday], .weekdayWide: weekdaysWide[weekday],
            .day: String(day), .dayPadded: String(key.suffix(2)),
            .month: String(month), .monthPadded: String(key.dropFirst(5).prefix(2)),
            .monthShort: months[month - 1], .monthWide: monthsWide[month - 1],
            .year: String(key.prefix(4)), .yearShort: String(key.dropFirst(2).prefix(2)),
        ]
        return parts.map { part in
            switch part {
            case let .literal(text): text
            case let .field(field): fields[field] ?? ""
            }
        }.joined()
    }

    /// The same label in SQL over `key` (an expression holding a `yyyy-MM-dd` key; NULL for anything else), every
    /// name and literal bound as a parameter.
    public func sql(key: String) -> RowListSQL.Fragment {
        func names(_ list: [String], over index: String) -> RowListSQL.Fragment {
            (
                "CASE \(index) " + list.indices.map { "WHEN \($0) THEN ?" }.joined(separator: " ") + " END",
                list.map { .text($0) }
            )
        }
        let weekday = "CAST(strftime('%w', \(key)) AS INTEGER)"
        let month = "(CAST(substr(\(key), 6, 2) AS INTEGER) - 1)"
        let fields: [Field: RowListSQL.Fragment] = [
            .weekday: names(weekdays, over: weekday), .weekdayWide: names(weekdaysWide, over: weekday),
            .day: ("CAST(CAST(substr(\(key), 9, 2) AS INTEGER) AS TEXT)", []),
            .dayPadded: ("substr(\(key), 9, 2)", []),
            .month: ("CAST(CAST(substr(\(key), 6, 2) AS INTEGER) AS TEXT)", []),
            .monthPadded: ("substr(\(key), 6, 2)", []),
            .monthShort: names(months, over: month), .monthWide: names(monthsWide, over: month),
            .year: ("substr(\(key), 1, 4)", []), .yearShort: ("substr(\(key), 3, 2)", []),
        ]
        let pieces: [RowListSQL.Fragment] = parts.map { part in
            switch part {
            case let .literal(text): ("?", [.text(text)])
            case let .field(field): fields[field] ?? ("''", [])
            }
        }
        // A key that is not a day has no label (NULL), as in Swift.
        let label = pieces.isEmpty ? "''" : pieces.map(\.sql).joined(separator: " || ")
        return ("(CASE WHEN date(\(key)) IS \(key) THEN \(label) END)", pieces.flatMap(\.arguments))
    }

    /// The fields a run of one pattern letter stands for ("EEE" → weekday); a year of any other length is the year.
    private static let fieldRuns: [String: Field] = [
        "E": .weekday, "EE": .weekday, "EEE": .weekday, "ccc": .weekday, "eee": .weekday,
        "EEEE": .weekdayWide, "cccc": .weekdayWide, "eeee": .weekdayWide,
        "d": .day, "dd": .dayPadded,
        "M": .month, "L": .month, "MM": .monthPadded, "LL": .monthPadded,
        "MMM": .monthShort, "LLL": .monthShort, "MMMM": .monthWide, "LLLL": .monthWide,
        "yy": .yearShort,
    ]

    /// A date pattern's parts; `nil` when it holds a field this type does not render.
    static func parse(_ pattern: String) -> [Part]? {
        var parts: [Part] = []
        var rest = Substring(pattern)
        var literal = ""
        while let first = rest.first {
            if first == "'" {
                // '' is a quote; 'text' is literal text.
                let quoted = rest.dropFirst().prefix { $0 != "'" }
                literal += quoted.isEmpty ? "'" : quoted
                rest = rest.dropFirst(quoted.count + 2)
                continue
            }
            guard first.isLetter, first.isASCII else {
                literal.append(first)
                rest = rest.dropFirst()
                continue
            }
            let run = String(rest.prefix { $0 == first })
            rest = rest.dropFirst(run.count)
            guard let field = fieldRuns[run] ?? (first == "y" ? .year : nil) else { return nil }
            if !literal.isEmpty {
                parts.append(.literal(literal))
                literal = ""
            }
            parts.append(.field(field))
        }
        if !literal.isEmpty {
            parts.append(.literal(literal))
        }
        return parts
    }
}

/// What ``UserTables/distinctValues(in:column:request:db:)`` reads: the rows (filters and quick search), the value
/// search, the cap, the clock of the day conditions and how the value search names a day.
public struct DistinctValuesRequest: Sendable, Hashable {
    public var query: RowQuery
    public var valueSearch: String
    public var limit: Int
    public var now: Date
    public var dayLabels: DayLabelFormat

    public init(
        query: RowQuery, valueSearch: String = "", limit: Int = RowListSQL.listLimit, now: Date,
        dayLabels: DayLabelFormat = .current
    ) {
        self.query = query
        self.valueSearch = valueSearch
        self.limit = limit
        self.now = now
        self.dayLabels = dayLabels
    }
}

public extension UserTables {
    /// The distinct values of `column` in `table` with their row counts, under `filters` and the quick `search`
    /// (the rows the grid would show without this column's own filters: the caller leaves those out), narrowed by
    /// `valueSearch`, at most `limit` (200 by default) in list order. Read-only; the column must be one of the
    /// table's own (never user text in SQL); a JSON column has no list.
    func distinctValues(
        in table: String, column: String, filters: [RowFilter] = [], search: String = "", valueSearch: String = "",
        limit: Int = RowListSQL.listLimit, now: Date = Date(), dayLabels: DayLabelFormat = .current
    ) async throws -> DistinctValues {
        try await database.read { db in
            try UserTables.distinctValues(
                in: table, column: column,
                request: DistinctValuesRequest(
                    query: RowQuery(filters: filters, search: search), valueSearch: valueSearch, limit: limit,
                    now: now, dayLabels: dayLabels
                ),
                db: db
            )
        }
    }

    /// ``distinctValues(in:column:filters:search:valueSearch:limit:now:dayLabels:)`` inside a caller-owned transaction.
    static func distinctValues(
        in table: String, column: String,
        request: DistinctValuesRequest, db: Database
    ) throws -> DistinctValues {
        let (query, valueSearch, limit, now) = (request.query, request.valueSearch, request.limit, request.now)
        let physical = try physicalName(of: table)
        let columns = try schema(of: table, db: db)
        guard let info = columns.first(where: { $0.name == column }) else {
            throw RowQueryError.unknownColumn(column)
        }
        guard info.type != .json else {
            throw RowQueryError.operatorNotAllowed(column: column, op: RowFilter.Operator.isAnyOf.label)
        }
        // The filters' own arguments come first: their `WHERE` sits inside the grouped query's subquery.
        let (whereText, whereArguments) = try whereSQL(query, columns: columns, now: now).build(db)
        let fragment = try RowListSQL.distinctSQL(
            expression: SQLIdentifier(column).quoted, type: info.type,
            source: ("FROM \(physical.quoted)\(whereText)", []), valueSearch: valueSearch, limit: limit,
            dayLabels: request.dayLabels
        )
        let arguments = whereArguments + StatementArguments(fragment.arguments.map(\.databaseValue))
        let rows = try Row.fetchAll(db, sql: fragment.sql, arguments: arguments).map { row in
            [
                jsonValue(row[0], as: .text), jsonValue(row[1], as: .number), jsonValue(row[2], as: .number),
                jsonValue(row[3], as: .number),
            ]
        }
        return RowListSQL.values(from: rows, type: info.type)
    }
}
