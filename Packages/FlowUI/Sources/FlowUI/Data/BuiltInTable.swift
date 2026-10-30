// BuiltInTable — the Data tab's read-only "Built-in" group (D-57, DESIGN §10): `builtin_device_events`, the device
// event log joined to the device cache. The grid, filters, search and sort run over the view through query mode's
// read-only path (so the allowlist in FlowStore stays the one guard); the SQL is built here with escaped literals.
// Pure and tested on macOS.

import FlowEngine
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
    static let hiddenByDefault: Set<String> = ["id"]

    // MARK: SQL

    /// A SQL string literal: single quotes doubled. Values never reach SQL any other way.
    static func literal(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }

    /// ` WHERE …` for the filters and search (ANDed), or empty.
    static func whereSQL(_ query: RowQuery, columns: [Column], now: Date) throws -> String {
        var conditions = try query.filters.map { filter -> String in
            guard let column = columns.first(where: { $0.name == filter.column }) else {
                throw RowQueryError.unknownColumn(filter.column)
            }
            return try condition(filter, column: column, now: now)
        }
        let term = query.search.trimmingCharacters(in: .whitespaces)
        if !term.isEmpty {
            let needle = literal(term.lowercased())
            let haystack = columns.filter { $0.name != "id" }
                .map { "instr(lower(COALESCE(CAST(\($0.expression) AS TEXT), '')), \(needle)) > 0" }
            conditions
                .append("(" + (haystack + ["CAST(id AS TEXT) = \(literal(term))"]).joined(separator: " OR ") + ")")
        }
        return conditions.isEmpty ? "" : " WHERE " + conditions.joined(separator: " AND ")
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

    /// The page query; the log is newest-first unless the user sorts.
    static func pageSQL(
        view: String, columns: [Column], query: RowQuery, page: PageRequest, now: Date
    ) throws -> String {
        let select = columns.map { "\($0.expression) AS \($0.name)" }.joined(separator: ", ")
        let order = query.sort.isEmpty
            ? " ORDER BY observed_at DESC, id DESC"
            : try orderSQL(query.sort, columns: columns)
        return try "SELECT \(select) FROM \(view)" + whereSQL(query, columns: columns, now: now)
            + order + " LIMIT \(page.limit) OFFSET \(page.offset)"
    }

    static func countSQL(view: String, columns: [Column], query: RowQuery, now: Date) throws -> String {
        try "SELECT COUNT(*) FROM \(view)" + whereSQL(query, columns: columns, now: now)
    }

    static func condition(_ filter: RowFilter, column: Column, now: Date) throws -> String {
        guard RowFilter.Operator.operators(for: column.type).contains(filter.op) else {
            throw RowQueryError.operatorNotAllowed(column: column.name, op: filter.op.label)
        }
        let expr = column.expression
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

    private static func textCondition(_ filter: RowFilter, expr: String) -> String {
        let value = literal(filter.value)
        switch filter.op {
        case .notEquals: return "(\(expr) IS NULL OR \(expr) <> \(value))"
        case .contains: return "\(expr) LIKE \(literal("%" + likeEscaped(filter.value) + "%")) ESCAPE '\\'"
        case .startsWith: return "\(expr) LIKE \(literal(likeEscaped(filter.value) + "%")) ESCAPE '\\'"
        case .isEmpty: return "(\(expr) IS NULL OR \(expr) = '')"
        case .isNotEmpty: return "(\(expr) IS NOT NULL AND \(expr) <> '')"
        default: return "\(expr) = \(value)"
        }
    }

    private static func number(_ text: String, column: String) throws -> Double {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)), value.isFinite else {
            throw RowQueryError.invalidValue(column: column, value: text, expected: "a number")
        }
        return value
    }

    private static func numberCondition(_ filter: RowFilter, expr: String, column: String) throws -> String {
        let value = try number(filter.value, column: column)
        if filter.op == .between {
            let other = try number(filter.secondValue, column: column)
            return "\(expr) BETWEEN \(min(value, other)) AND \(max(value, other))"
        }
        let symbol = [.ne: "<>", .gt: ">", .ge: ">=", .lt: "<", .le: "<="][filter.op] ?? "="
        return "\(expr) \(symbol) \(value)"
    }

    private static func timestamp(_ text: String, column: String) throws -> String {
        guard let value = TypeInference.timestamp(from: text) else {
            throw RowQueryError.invalidValue(column: column, value: text, expected: "a date (2026-09-30 or ISO-8601)")
        }
        return literal(value)
    }

    private static func datetimeCondition(
        _ filter: RowFilter, expr: String, column: String, now: Date
    ) throws -> String {
        switch filter.op {
        case .last24Hours, .last7Days:
            let span: TimeInterval = filter.op == .last24Hours ? 86400 : 7 * 86400
            return "\(expr) >= \(literal(StoreTimestamp.string(from: now.addingTimeInterval(-span))))"
        case .between:
            let bounds = try [timestamp(filter.value, column: column), timestamp(filter.secondValue, column: column)]
            return "\(expr) BETWEEN \(bounds.min() ?? "") AND \(bounds.max() ?? "")"
        default:
            return try "\(expr) \(filter.op == .before ? "<" : ">") \(timestamp(filter.value, column: column))"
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
