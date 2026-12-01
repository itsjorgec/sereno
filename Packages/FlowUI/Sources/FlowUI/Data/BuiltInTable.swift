// BuiltInTable — the Data tab's read-only "Built-in" group (D-57, DESIGN §10): `builtin_device_events`, the device
// event log joined to the device cache, and the run views `builtin_flow_runs` / `builtin_flows` (D-57 note
// 2026-11-15). The grid, filters, search and sort run over the view through query mode's read-only path (so the
// allowlist in FlowStore stays the one guard); the SQL is built here with escaped literals. Pure and tested on macOS.

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation

enum BuiltInTable {
    /// The view behind the "Device events" row.
    static let deviceEvents = "builtin_device_events"
    /// The view behind the "Flow runs" row: one row per run.
    static let flowRuns = "builtin_flow_runs"
    /// The view behind the "Flows" row: one row per Flow.
    static let flows = "builtin_flows"

    /// Every built-in name; `UserTables.builtinViews` is the store's allowlist, this is its UI face.
    static let all = UserTables.builtinViews

    /// What the overview, breadcrumb and export file name call each built-in.
    static func title(of name: String) -> String {
        switch name {
        case deviceEvents: "Device events"
        case flowRuns: "Flow runs"
        case flows: "Flows"
        default: name
        }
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
        // ADR 0041 §7, D-158: shown after Device only while more than one home exists (`DataModel.showsHomeColumn`).
        Column(name: "home", type: .text, expression: "home"),
        Column(name: "room", type: .text, expression: "room"),
        Column(name: "capability", type: .text, expression: "capability"),
        Column(name: "value", type: .text, expression: "value"),
        Column(name: "previous", type: .text, expression: "previous"),
        Column(name: "kind", type: .text, expression: "kind"),
        Column(name: "device_id", type: .text, expression: "device_id"),
        Column(name: "home_id", type: .text, expression: "home_id"),
        Column(name: "id", type: .number, expression: "id"),
    ]

    /// Started, Flow, status, duration and the counts first; ids last and hidden. The names are the view's own.
    static let flowRunColumns: [Column] = [
        Column(name: "started_at", type: .datetime, expression: "started_at"),
        Column(name: "flow_name", type: .text, expression: "flow_name"),
        Column(name: "home", type: .text, expression: "home"),
        Column(name: "status", type: .text, expression: "status"),
        Column(name: "duration_ms", type: .number, expression: "duration_ms"),
        Column(name: "trigger_name", type: .text, expression: "trigger_name"),
        Column(name: "trigger_type", type: .text, expression: "trigger_type"),
        Column(name: "steps", type: .number, expression: "steps"),
        Column(name: "retries", type: .number, expression: "retries"),
        Column(name: "failed_step", type: .text, expression: "failed_step"),
        Column(name: "error_code", type: .text, expression: "error_code"),
        Column(name: "error_message", type: .text, expression: "error_message"),
        Column(name: "error_action", type: .text, expression: "error_action"),
        Column(name: "finished_at", type: .datetime, expression: "finished_at"),
        Column(name: "flow_enabled", type: .boolean, expression: "flow_enabled"),
        Column(name: "flow_slug", type: .text, expression: "flow_slug"),
        Column(name: "trigger_slug", type: .text, expression: "trigger_slug"),
        Column(name: "flow_id", type: .text, expression: "flow_id"),
        Column(name: "home_id", type: .text, expression: "home_id"),
        Column(name: "id", type: .text, expression: "id"),
    ]

    /// Name, state, trigger, last run and the 24-hour counts first; `id` last and hidden.
    static let flowColumns: [Column] = [
        Column(name: "name", type: .text, expression: "name"),
        Column(name: "home", type: .text, expression: "home"),
        Column(name: "slug", type: .text, expression: "slug"),
        Column(name: "enabled", type: .boolean, expression: "enabled"),
        Column(name: "trigger_type", type: .text, expression: "trigger_type"),
        Column(name: "last_run_at", type: .datetime, expression: "last_run_at"),
        Column(name: "last_run_status", type: .text, expression: "last_run_status"),
        Column(name: "runs_24h", type: .number, expression: "runs_24h"),
        Column(name: "failures_24h", type: .number, expression: "failures_24h"),
        Column(name: "version", type: .number, expression: "version"),
        Column(name: "created_at", type: .datetime, expression: "created_at"),
        Column(name: "updated_at", type: .datetime, expression: "updated_at"),
        Column(name: "home_id", type: .text, expression: "home_id"),
        Column(name: "id", type: .text, expression: "id"),
    ]

    static func columns(of name: String) -> [Column] {
        switch name {
        case deviceEvents: deviceEventColumns
        case flowRuns: flowRunColumns
        case flows: flowColumns
        default: []
        }
    }

    /// The view's own columns, in the view's order: what query mode and its autocomplete name (the device events
    /// grid's `device` is derived; the run views' grid columns are the view's, reordered).
    static func viewColumns(of name: String) -> [GridColumn] {
        let names: [String]
        switch name {
        case deviceEvents:
            return [
                GridColumn(name: "id", type: .number), GridColumn(name: "observed_at", type: .datetime),
                GridColumn(name: "device_id", type: .text), GridColumn(name: "device_name", type: .text),
                GridColumn(name: "room", type: .text), GridColumn(name: "capability", type: .text),
                GridColumn(name: "value", type: .text), GridColumn(name: "previous", type: .text),
                GridColumn(name: "kind", type: .text), GridColumn(name: "home_id", type: .text),
                GridColumn(name: "home", type: .text),
            ]
        case flowRuns:
            names = [
                "id", "flow_id", "flow_slug", "flow_name", "flow_enabled", "trigger_slug", "trigger_name",
                "trigger_type", "status", "started_at", "finished_at", "duration_ms", "error_code", "error_message",
                "error_action", "steps", "retries", "failed_step", "home_id", "home",
            ]
        case flows:
            names = [
                "id", "slug", "name", "enabled", "version", "created_at", "updated_at", "trigger_type", "last_run_at",
                "last_run_status", "runs_24h", "failures_24h", "home_id", "home",
            ]
        default:
            return []
        }
        let columns = columns(of: name)
        return names.compactMap { column in
            columns.first { $0.name == column }.map { GridColumn(name: $0.name, type: $0.type) }
        }
    }

    /// Columns hidden when the table first opens, across the built-ins (each hides the ones it has).
    /// `device_id` is the exact device filter "View history in Data" sets (the visible `device` column falls back
    /// to the id and is ambiguous when two devices share a name); the ids are not searched or exported.
    static let hiddenByDefault: Set<String> = ["id", "device_id", "flow_id", "home_id"]

    /// The Home column, hidden as well while one home or none exists (D-158).
    static let homeColumn = "home"

    /// The page order when the user has not sorted: newest first for the logs, by name for Flows.
    static func defaultOrder(of name: String) -> String {
        switch name {
        case flowRuns: " ORDER BY started_at DESC, id DESC"
        case flows: " ORDER BY name ASC, id ASC"
        default: " ORDER BY observed_at DESC, id DESC"
        }
    }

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
            // Unicode case folding, as `UserTables`' quick search and the in-memory tables (`sereno_lower`).
            let lower = RowListSQL.Functions.lower
            let parts = searched.map { "instr(\(lower)(COALESCE(CAST(\($0.expression) AS TEXT), '')), ?) > 0" }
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
        let order = query.sort.isEmpty ? defaultOrder(of: view) : try orderSQL(query.sort, columns: columns)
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
            valueSearch: request.valueSearch, limit: request.limit, dayLabels: request.dayLabels
        )
        return Statement(sql: sql, arguments: arguments)
    }

    static func condition(_ filter: RowFilter, column: Column, now: Date) throws -> Statement {
        guard RowFilter.Operator.operators(for: column.type).contains(filter.op) else {
            throw RowQueryError.operatorNotAllowed(column: column.name, op: filter.op.label)
        }
        let expr = column.expression
        if filter.op.isListOrDayOperator {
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
        // As user tables store them: 1 / 0 (`UserTables.condition`).
        case .boolean: return Statement(sql: "\(expr) = \(filter.op == .isTrue ? 1 : 0)")
        case .json: throw RowQueryError.operatorNotAllowed(column: column.name, op: filter.op.label)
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
        default:
            // "before", "after", "between": a bare date is a local day, a timestamp an instant; FlowStore's builder.
            let (sql, arguments) = try RowListSQL.dateCondition(filter, expression: expr, column: column)
            return Statement(sql: sql, arguments: arguments)
        }
    }

    // MARK: Rows

    /// A query-mode result as a ``RowPage``: a numeric column `id` becomes the row identity; a view whose ids are
    /// text (the run views' UUIDs) numbers its rows by position from `offset`, which is enough for a read-only grid.
    /// Boolean columns come back from SQLite as 1 / 0 and are shown as booleans.
    static func page(
        from result: QueryResult, columns: [Column], total: Int, matching: Int, offset: Int
    ) -> RowPage {
        let idIndex = columns.firstIndex { $0.name == "id" && $0.type == .number }
        let booleans = columns.indices.filter { columns[$0].type == .boolean }
        let rows = result.rows.enumerated().map { position, row in
            var values = row
            for index in booleans where index < values.count {
                if let number = values[index].doubleValue {
                    values[index] = .bool(number != 0)
                }
            }
            let id = idIndex.flatMap { values[$0].doubleValue }.map { Int64($0) } ?? Int64(offset + position + 1)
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

    /// The overview row of a run view from ``runViewStatsSQL(of:)``'s one row: count, oldest and newest timestamp.
    /// The size is unknown (the views hold no payloads of their own).
    static func runViewSummary(_ view: String, stats: QueryResult) -> UserTableSummary {
        let row = stats.rows.first ?? []
        func date(_ index: Int) -> Date? {
            row.indices.contains(index) ? row[index].stringValue.flatMap(StoreTimestamp.date(from:)) : nil
        }
        let oldest = date(1)
        return UserTableSummary(
            info: UserTableInfo(
                name: view, rowCount: row.first?.intValue ?? 0, declaredColumns: [], sizeBytes: nil, createdAt: oldest
            ),
            createdAt: oldest, lastWriteAt: date(2)
        )
    }

    /// The grid's text when an unfiltered built-in has no rows.
    static func emptyText(of name: String?) -> String {
        switch name {
        case flowRuns: "No Flow has run yet."
        case flows: "No Flows yet."
        default: "No device events recorded yet."
        }
    }

    // MARK: Custom capability names (D-132)

    /// What a Device events cell shows instead of what is stored: the alias name of a `custom(…)` capability with
    /// its slug in the tooltip, or a value as the alias writes it. Display only: filters, header-menu value lists,
    /// search and SQL keep reading the stored slug and the raw value (ADR 0037 §4).
    struct CellDisplay: Equatable {
        var text: String
        var tooltip: String?
    }

    /// The Capability cell of `slug` (D-132): the alias name, hovering "custom(<UUID>)" over "stored as this slug;
    /// shown as “<Name>”"; `nil` for a standard capability, a marker and a custom with no alias (shown as stored).
    static func capabilityDisplay(_ slug: String, aliases: CapabilityAliasTable) -> CellDisplay? {
        guard let capability = Capability(string: slug), let alias = aliases.alias(for: capability) else { return nil }
        return CellDisplay(text: alias.name, tooltip: storedSlugTooltip(slug: slug, name: alias.name))
    }

    /// The tooltip of a renamed Capability cell (D-132).
    static func storedSlugTooltip(slug: String, name: String) -> String {
        "\(slug)\nstored as this slug; shown as \u{201C}\(name)\u{201D}"
    }

    /// The Value or Previous cell of a row whose capability is `slug` (D-132): a List value its label, a number with
    /// the alias's unit; `nil` when the capability has no alias or the cell holds no JSON value (shown as stored).
    static func valueDisplay(
        _ stored: JSONValue,
        capability slug: String,
        aliases: CapabilityAliasTable
    ) -> CellDisplay? {
        guard let capability = Capability(string: slug), let alias = aliases.alias(for: capability),
              let text = stored.stringValue, let data = text.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data), !value.isNull
        else { return nil }
        return CellDisplay(text: alias.text(value), tooltip: nil)
    }

    /// The run views in overview order.
    static let runViews = [flowRuns, flows]

    /// Count, oldest and newest of a run view, read through the query path like its pages.
    static func runViewStatsSQL(of view: String) -> String {
        view == flowRuns
            ? "SELECT count(*), min(started_at), max(coalesce(finished_at, started_at)) FROM builtin_flow_runs"
            : "SELECT count(*), min(created_at), max(updated_at) FROM builtin_flows"
    }
}
