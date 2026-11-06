// BuiltInTable — the Data tab's read-only "Built-in" group (D-57, DESIGN §10): `builtin_device_events`, the device
// event log joined to the device cache. The grid, filters, search and sort run over the view through query mode's
// read-only path (so the allowlist in FlowStore stays the one guard); the SQL is built here with escaped literals.
// Pure and tested on macOS.

import FlowEngine
import FlowServices
import FlowStore
import Foundation

enum BuiltInTable {
    /// The view behind the "Device events" row.
    static let deviceEvents = "builtin_device_events"

    /// Every built-in name; `UserTables.builtinViews` is the store's allowlist, this is its UI face.
    static let all = UserTables.builtinViews

    /// What the overview, breadcrumb and export file name call each built-in.
    static func title(of name: String) -> String {
        name == deviceEvents ? "Device events" : name
    }

    static func isBuiltIn(_ name: String?) -> Bool {
        name.map(all.contains) ?? false
    }

    /// A grid column and the SQL expression that reads it from the view.
    struct Column: Equatable {
        let name: String
        let type: ColumnType
        let expression: String

        var info: ColumnInfo {
            ColumnInfo(name: name, declaredType: "", type: type, isGenerated: false, isPrimaryKey: name == "id")
        }
    }

    /// Observed at, device, room, capability, value, previous, kind (D-57); `id` last and hidden by default —
    /// the grid needs it as the row's identity.
    static let deviceEventColumns: [Column] = [
        Column(name: "observed_at", type: .datetime, expression: "observed_at"),
        Column(name: "device", type: .text, expression: "COALESCE(device_name, device_id)"),
        Column(name: "room", type: .text, expression: "room"),
        Column(name: "capability", type: .text, expression: "capability"),
        Column(name: "value", type: .text, expression: "value"),
        Column(name: "previous", type: .text, expression: "previous"),
        Column(name: "kind", type: .text, expression: "kind"),
        Column(name: "device_id", type: .text, expression: "device_id"),
        Column(name: "id", type: .number, expression: "id"),
    ]

    static func columns(of name: String) -> [Column] {
        name == deviceEvents ? deviceEventColumns : []
    }

    /// The view's own columns, what query mode and its autocomplete name (the grid's `device` is derived).
    static func viewColumns(of name: String) -> [GridColumn] {
        guard name == deviceEvents else { return [] }
        return [
            GridColumn(name: "id", type: .number), GridColumn(name: "observed_at", type: .datetime),
            GridColumn(name: "device_id", type: .text), GridColumn(name: "device_name", type: .text),
            GridColumn(name: "room", type: .text), GridColumn(name: "capability", type: .text),
            GridColumn(name: "value", type: .text), GridColumn(name: "previous", type: .text),
            GridColumn(name: "kind", type: .text),
        ]
    }

    /// Columns hidden when the table first opens.
    /// `device_id` is the exact device filter "View history in Data" sets (the visible `device` column falls back
    /// to the id and is ambiguous when two devices share a name); neither is searched or exported.
    static let hiddenByDefault: Set<String> = ["id", "device_id"]

    // MARK: SQL

    /// SQL with `?` placeholders and the values bound to them, in order. Only identifiers from the fixed column
    /// table are spliced into the text; every filter, search and date value travels as an argument.
    struct Statement: Equatable {
        var sql: String
        var arguments: [QueryArgument] = []

        static func + (lhs: Statement, rhs: Statement) -> Statement {
            Statement(sql: lhs.sql + rhs.sql, arguments: lhs.arguments + rhs.arguments)
        }
    }

    /// ` WHERE …` for the filters and search (ANDed), or empty.
    static func whereSQL(_ query: RowQuery, columns: [Column], now: Date) throws -> Statement {
        var conditions = try query.filters.map { filter -> Statement in
            guard let column = columns.first(where: { $0.name == filter.column }) else {
                throw RowQueryError.unknownColumn(filter.column)
            }
            return try condition(filter, column: column, now: now)
        }
        if let implied = impliedKind(query, columns: columns) {
            conditions.append(implied)
        }
        let term = query.search.trimmingCharacters(in: .whitespaces)
        if !term.isEmpty {
            let searched = columns.filter { !hiddenByDefault.contains($0.name) }
            let parts = searched.map { "instr(lower(COALESCE(CAST(\($0.expression) AS TEXT), '')), ?) > 0" }
            conditions.append(Statement(
                sql: "(" + (parts + ["CAST(id AS TEXT) = ?"]).joined(separator: " OR ") + ")",
                arguments: searched.map { _ in .text(term.lowercased()) } + [.text(term)]
            ))
        }
        guard !conditions.isEmpty else { return Statement(sql: "") }
        return Statement(
            sql: " WHERE " + conditions.map(\.sql).joined(separator: " AND "),
            arguments: conditions.flatMap(\.arguments)
        )
    }

    /// `kind = 'state'`, added when a filter says `capability is <a real capability>`. The log writes a capability
    /// name only on state rows; reachability and added/removed rows carry the markers `reachable` and `device`
    /// (`DeviceLogMapping`), so the extra condition never changes the result. It lets SQLite seek the v008 index
    /// `(device_id, kind, capability, observed_at)` on the capability too, which "View history in Data" relies on
    /// without a third chip. The value is a bound parameter. A filter on a marker adds nothing.
    static func impliedKind(_ query: RowQuery, columns: [Column]) -> Statement? {
        guard columns.contains(where: { $0.name == "kind" }) else { return nil }
        let markers = [DeviceLogCapability.reachable, DeviceLogCapability.device]
        let named = query.filters.contains { filter in
            filter.column == "capability" && filter.op == .equals && !markers.contains(filter.value)
        }
        return named ? Statement(sql: "kind = ?", arguments: [.text(DeviceLogEntry.Kind.state.rawValue)]) : nil
    }

    /// ` ORDER BY …, id` — `id` last so paging is stable when sort keys tie.
    static func orderSQL(_ sort: [RowSort], columns: [Column]) throws -> String {
        var terms = try sort.map { key -> String in
            guard let column = columns.first(where: { $0.name == key.column }) else {
                throw RowQueryError.unknownColumn(key.column)
            }
            return "\(column.expression) \(key.ascending ? "ASC" : "DESC")"
        }
        if !sort.contains(where: { $0.column == "id" }) {
            terms.append("id DESC")
        }
        return " ORDER BY " + terms.joined(separator: ", ")
    }

    /// The page query; the log is newest-first unless the user sorts. Limit and offset are integers from
    /// ``PageRequest``, never user text.
    static func pageSQL(
        view: String, columns: [Column], query: RowQuery, page: PageRequest, now: Date
    ) throws -> Statement {
        let select = columns.map { "\($0.expression) AS \($0.name)" }.joined(separator: ", ")
        let order = query.sort.isEmpty
            ? " ORDER BY observed_at DESC, id DESC"
            : try orderSQL(query.sort, columns: columns)
        let filter = try whereSQL(query, columns: columns, now: now)
        return Statement(sql: "SELECT \(select) FROM \(view)") + filter
            + Statement(sql: order + " LIMIT \(page.limit) OFFSET \(page.offset)")
    }

    static func countSQL(view: String, columns: [Column], query: RowQuery, now: Date) throws -> Statement {
        try Statement(sql: "SELECT COUNT(*) FROM \(view)") + whereSQL(query, columns: columns, now: now)
    }

    /// The value list of `column` (D-106) under the request's filters and search: FlowStore's grouped list query
    /// (`RowListSQL.distinctSQL`) over the view, run through query mode's read-only path like the page. The column
    /// comes from the fixed column table, never from user text.
    static func distinctSQL(
        view: String, columns: [Column], column name: String, request: DistinctValuesRequest
    ) throws -> Statement {
        guard let column = columns.first(where: { $0.name == name }) else { throw RowQueryError.unknownColumn(name) }
        let filter = try whereSQL(request.query, columns: columns, now: request.now)
        let (sql, arguments) = RowListSQL.distinctSQL(
            expression: column.expression, type: column.type, source: ("FROM \(view)" + filter.sql, filter.arguments),
            valueSearch: request.valueSearch, limit: request.limit
        )
        return Statement(sql: sql, arguments: arguments)
    }

    static func condition(_ filter: RowFilter, column: Column, now: Date) throws -> Statement {
        guard RowFilter.Operator.operators(for: column.type).contains(filter.op) else {
            throw RowQueryError.operatorNotAllowed(column: column.name, op: filter.op.label)
        }
        let expr = column.expression
        if filter.op.takesValueList || filter.op == .today || filter.op == .last30Days {
            // The one builder FlowStore uses for user tables too (D-106), so the two cannot drift.
            let (sql, arguments) = try RowListSQL.condition(
                filter, expression: expr, type: column.type, column: column.name, now: now
            )
            return Statement(sql: sql, arguments: arguments)
        }
        switch column.type {
        case .text: return textCondition(filter, expr: expr)
        case .number: return try numberCondition(filter, expr: expr, column: column.name)
        case .datetime: return try datetimeCondition(filter, expr: expr, column: column.name, now: now)
        case .boolean, .json: throw RowQueryError.operatorNotAllowed(column: column.name, op: filter.op.label)
        }
    }

    private static func likeEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private static func textCondition(_ filter: RowFilter, expr: String) -> Statement {
        switch filter.op {
        case .notEquals: Statement(sql: "(\(expr) IS NULL OR \(expr) <> ?)", arguments: [.text(filter.value)])
        case .contains:
            Statement(sql: "\(expr) LIKE ? ESCAPE '\\'", arguments: [.text("%" + likeEscaped(filter.value) + "%")])
        case .startsWith:
            Statement(sql: "\(expr) LIKE ? ESCAPE '\\'", arguments: [.text(likeEscaped(filter.value) + "%")])
        case .isEmpty: Statement(sql: "(\(expr) IS NULL OR \(expr) = '')")
        case .isNotEmpty: Statement(sql: "(\(expr) IS NOT NULL AND \(expr) <> '')")
        default: Statement(sql: "\(expr) = ?", arguments: [.text(filter.value)])
        }
    }

    private static func number(_ text: String, column: String) throws -> Double {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)), value.isFinite else {
            throw RowQueryError.invalidValue(column: column, value: text, expected: "a number")
        }
        return value
    }

    private static func numberCondition(_ filter: RowFilter, expr: String, column: String) throws -> Statement {
        let value = try number(filter.value, column: column)
        if filter.op == .between {
            let other = try number(filter.secondValue, column: column)
            return Statement(
                sql: "\(expr) BETWEEN ? AND ?",
                arguments: [.number(min(value, other)), .number(max(value, other))]
            )
        }
        let symbol = [.ne: "<>", .gt: ">", .ge: ">=", .lt: "<", .le: "<="][filter.op] ?? "="
        return Statement(sql: "\(expr) \(symbol) ?", arguments: [.number(value)])
    }

    private static func timestamp(_ text: String, column: String) throws -> QueryArgument {
        guard let value = TypeInference.timestamp(from: text) else {
            throw RowQueryError.invalidValue(column: column, value: text, expected: "a date (2026-09-30 or ISO-8601)")
        }
        return .text(value)
    }

    private static func datetimeCondition(
        _ filter: RowFilter, expr: String, column: String, now: Date
    ) throws -> Statement {
        switch filter.op {
        case .last24Hours, .last7Days:
            let span: TimeInterval = filter.op == .last24Hours ? 86400 : 7 * 86400
            return Statement(
                sql: "\(expr) >= ?",
                arguments: [.text(StoreTimestamp.string(from: now.addingTimeInterval(-span)))]
            )
        case .between:
            let bounds = try [timestamp(filter.value, column: column), timestamp(filter.secondValue, column: column)]
            let ordered = bounds.sorted { lhs, rhs in
                if case let .text(left) = lhs, case let .text(right) = rhs {
                    return left < right
                }
                return false
            }
            return Statement(sql: "\(expr) BETWEEN ? AND ?", arguments: ordered)
        default:
            return try Statement(
                sql: "\(expr) \(filter.op == .before ? "<" : ">") ?", arguments: [timestamp(
                    filter.value,
                    column: column
                )]
            )
        }
    }

    // MARK: Rows

    /// A query-mode result as a ``RowPage``: column `id` becomes the row identity.
    static func page(
        from result: QueryResult, columns: [Column], total: Int, matching: Int, offset: Int
    ) -> RowPage {
        let idIndex = columns.firstIndex { $0.name == "id" }
        let rows = result.rows.map { values in
            let id = idIndex.flatMap { values[$0].doubleValue }.map { Int64($0) } ?? 0
            return TableRow(id: id, values: values)
        }
        return RowPage(
            columns: columns.map(\.info), rows: rows, totalCount: total, matchingCount: matching, offset: offset
        )
    }

    /// The overview row for the log, from ``DeviceLogStats``.
    static func summary(_ stats: DeviceLogStats) -> UserTableSummary {
        UserTableSummary(
            info: UserTableInfo(
                name: deviceEvents, rowCount: stats.rows, declaredColumns: [], sizeBytes: Int64(stats.bytes),
                createdAt: stats.oldest
            ),
            createdAt: stats.oldest, lastWriteAt: stats.newest
        )
    }
}
