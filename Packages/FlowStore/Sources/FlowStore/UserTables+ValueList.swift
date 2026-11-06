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

    /// "is any of", "is none of", "today" or "last 30 days" over `expression` (a quoted column or a fixed view
    /// expression).
    ///
    /// Empty is what "is empty" means for text, for every type: NULL or `''`. "is none of" keeps the rows whose value
    /// is empty unless "(Empty)" (`nil`) is in the list, as Excel keeps blanks unless "(Blanks)" is unticked; without
    /// that a NULL would drop out of every "none of" filter, since `NULL NOT IN (…)` is not true. An empty "any of"
    /// list matches nothing, an empty "none of" list everything. Numbers compare as numbers (`10` matches `10.0`),
    /// booleans as 1 / 0, dates by their UTC day (`substr(value, 1, 10)`, the day rule of the stored timestamps).
    public static func condition(
        _ filter: RowFilter, expression: String, type: ColumnType, column: String, now: Date
    ) throws -> Fragment {
        switch filter.op {
        case .today:
            let start = utcDayStart(of: now)
            return (
                "(\(expression) >= ? AND \(expression) < ?)",
                [
                    .text(StoreTimestamp.string(from: start)),
                    .text(StoreTimestamp.string(from: start.addingTimeInterval(86400))),
                ]
            )
        case .last30Days:
            return ("\(expression) >= ?", [.text(StoreTimestamp.string(from: now.addingTimeInterval(-30 * 86400)))])
        default:
            return try listCondition(filter, expression: expression, type: type, column: column)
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
        let compared = type == .datetime ? "substr(\(expression), 1, 10)" : expression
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
            // A number column can hold text a key reads back as written (a stray string in a REAL column).
            if let number = Double(key.trimmingCharacters(in: .whitespaces)), number.isFinite {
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
            guard isDayKey(key) else {
                throw RowQueryError.invalidValue(column: column, value: key, expected: "a day (2026-09-30)")
            }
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

    /// `yyyy-MM-dd`, a real calendar day.
    public static func isDayKey(_ text: String) -> Bool {
        guard text.count == 10 else { return false }
        let style = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        // The parser rolls 2026-02-30 over to March; a real day formats back to itself.
        guard let date = try? style.parse(text) else { return false }
        return style.format(date) == text
    }

    /// Midnight UTC of `date`'s UTC day.
    public static func utcDayStart(of date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.startOfDay(for: date)
    }

    /// The UTC day key of `date` (`2026-11-06`).
    public static func dayKey(of date: Date) -> String {
        String(StoreTimestamp.string(from: date).prefix(10))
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
            if type == .number, let number = Double(text), number.isFinite {
                return numberKey(number)
            }
            return text
        case .array, .object:
            let data = try? JSONEncoder().encode(value)
            return data.flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    // MARK: Value lists

    /// The list's grouped query over `source` (`FROM … WHERE …`, its own arguments first):
    /// `SELECT k, COUNT(*) AS n, COUNT(*) OVER () AS total, SUM(COUNT(*)) OVER () AS rows … GROUP BY k … ORDER BY …
    /// LIMIT limit` (the window sums run over every group, before the limit). `k` is the
    /// value's key expression (empty text and NULL are one entry; a date is its UTC day); `valueSearch` keeps the
    /// keys containing it (ASCII case-insensitive, as "contains"), and "(Empty)" when its label does. Text orders
    /// case-insensitively then exactly, numbers and booleans ascending, dates newest first; "(Empty)" is last.
    public static func distinctSQL(
        expression: String, type: ColumnType, source: Fragment, valueSearch: String, limit: Int
    ) -> Fragment {
        let key = switch type {
        case .datetime: "NULLIF(substr(\(expression), 1, 10), '')"
        // Booleans list, order and search as the words their keys are, not as the stored 1 / 0.
        case .boolean:
            "CASE WHEN \(expression) IS NULL OR \(expression) = '' THEN NULL"
                + " WHEN \(expression) THEN 'true' ELSE 'false' END"
        default: "NULLIF(\(expression), '')"
        }
        var sql = "SELECT k, COUNT(*) AS n, COUNT(*) OVER () AS total, SUM(COUNT(*)) OVER () AS rows"
            + " FROM (SELECT \(key) AS k \(source.sql)) GROUP BY k"
        var arguments = source.arguments
        let term = valueSearch.trimmingCharacters(in: .whitespaces).lowercased()
        if !term.isEmpty {
            sql += " HAVING ((k IS NULL AND ? = 1) OR instr(lower(CAST(k AS TEXT)), ?) > 0)"
            arguments += [.number(emptyLabel.lowercased().contains(term) ? 1 : 0), .text(term)]
        }
        let order = switch type {
        case .text, .json: "k IS NULL, lower(k), k"
        case .datetime: "k IS NULL, k DESC"
        case .number, .boolean: "k IS NULL, k"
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

    /// What the checklist calls the empty entry; the value search finds it by this label.
    public static let emptyLabel = "(Empty)"
}

/// What ``UserTables/distinctValues(in:column:request:db:)`` reads: the rows (filters and quick search), the value
/// search, the cap and the clock of the day conditions.
public struct DistinctValuesRequest: Sendable, Hashable {
    public var query: RowQuery
    public var valueSearch: String
    public var limit: Int
    public var now: Date

    public init(query: RowQuery, valueSearch: String = "", limit: Int = RowListSQL.listLimit, now: Date) {
        self.query = query
        self.valueSearch = valueSearch
        self.limit = limit
        self.now = now
    }
}

public extension UserTables {
    /// The distinct values of `column` in `table` with their row counts, under `filters` and the quick `search`
    /// (the rows the grid would show without this column's own filters: the caller leaves those out), narrowed by
    /// `valueSearch`, at most `limit` (200 by default) in list order. Read-only; the column must be one of the
    /// table's own (never user text in SQL); a JSON column has no list.
    func distinctValues(
        in table: String, column: String, filters: [RowFilter] = [], search: String = "", valueSearch: String = "",
        limit: Int = RowListSQL.listLimit, now: Date = Date()
    ) async throws -> DistinctValues {
        try await database.read { db in
            try UserTables.distinctValues(
                in: table, column: column,
                request: DistinctValuesRequest(
                    query: RowQuery(filters: filters, search: search), valueSearch: valueSearch, limit: limit,
                    now: now
                ),
                db: db
            )
        }
    }

    /// ``distinctValues(in:column:filters:search:valueSearch:limit:now:)`` inside a caller-owned transaction.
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
            source: ("FROM \(physical.quoted)\(whereText)", []), valueSearch: valueSearch, limit: limit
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
