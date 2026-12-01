// UserTables+Query — the Data tab's read side: schema, filtered/sorted/paged rows, delete, rename, export and the
// read-only SQL query mode (DESIGN §10 "Data tab", D-33, PRD §9.3). All SQL stays in FlowStore (ADR 0027 §3).
import FlowEngine
import Foundation
import GRDB
import SQLite3

// MARK: - Schema

/// One column of a user table as `PRAGMA table_xinfo` reports it, with the Data tab's logical type.
public struct ColumnInfo: Sendable, Hashable, Identifiable {
    /// The column name (`id`, `data`, `created_at`, `updated_at`, or a generated column).
    public let name: String
    /// The SQLite declared type (`INTEGER`, `TEXT`, `REAL`, or empty).
    public let declaredType: String
    /// What the grid, the filters and the autocomplete treat the column as.
    public let type: ColumnType
    /// A `VIRTUAL`/`STORED` generated column — a declared or promoted key of `data`.
    public let isGenerated: Bool
    /// Part of the primary key (only `id`).
    public let isPrimaryKey: Bool

    public var id: String {
        name
    }

    /// One of the four columns every user table has.
    public var isBuiltIn: Bool {
        !isGenerated && UserTables.reservedColumnNames.contains(name)
    }

    public init(name: String, declaredType: String, type: ColumnType, isGenerated: Bool, isPrimaryKey: Bool) {
        self.name = name
        self.declaredType = declaredType
        self.type = type
        self.isGenerated = isGenerated
        self.isPrimaryKey = isPrimaryKey
    }
}

/// An overview row: ``UserTableInfo`` plus the first and last write (DESIGN §10 "Created", "Last write").
public struct UserTableSummary: Sendable, Hashable, Identifiable {
    public let info: UserTableInfo
    /// The oldest row's `created_at`. The v001 schema keeps no table-creation time, so an empty table has none.
    public let createdAt: Date?
    /// The newest `updated_at` — the last insert or upsert.
    public let lastWriteAt: Date?

    public var id: String {
        info.name
    }

    public var name: String {
        info.name
    }

    public init(info: UserTableInfo, createdAt: Date?, lastWriteAt: Date?) {
        self.info = info
        self.createdAt = createdAt
        self.lastWriteAt = lastWriteAt
    }
}

// MARK: - Filters, sort, paging

/// One sort key; the grid's order is a list of them (click = primary, ⇧-click = secondary).
public struct RowSort: Sendable, Hashable {
    public var column: String
    public var ascending: Bool

    public init(column: String, ascending: Bool = true) {
        self.column = column
        self.ascending = ascending
    }
}

/// Filters, quick search and sort — what "filtered" means for the grid and for export.
public struct RowQuery: Sendable, Hashable {
    public var filters: [RowFilter]
    /// Case-insensitive substring over `data` and `created_at`, or an exact `id`.
    public var search: String
    public var sort: [RowSort]

    public init(filters: [RowFilter] = [], search: String = "", sort: [RowSort] = []) {
        self.filters = filters
        self.search = search
        self.sort = sort
    }

    /// No filter and no search: every row matches.
    public var isUnfiltered: Bool {
        filters.isEmpty && search.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// A page window.
public struct PageRequest: Sendable, Hashable {
    public var offset: Int
    public var limit: Int

    public init(offset: Int = 0, limit: Int = 25) {
        self.offset = max(0, offset)
        self.limit = max(1, limit)
    }
}

/// One stored row: its `id` and one value per column, aligned with ``RowPage/columns``.
public struct TableRow: Sendable, Hashable, Identifiable {
    public let id: Int64
    public let values: [JSONValue]

    public init(id: Int64, values: [JSONValue]) {
        self.id = id
        self.values = values
    }
}

/// A page of rows with the counts the footer shows (DESIGN §10 "range, filtered count").
public struct RowPage: Sendable, Hashable {
    public let columns: [ColumnInfo]
    public let rows: [TableRow]
    /// Rows in the table.
    public let totalCount: Int
    /// Rows matching the filters and search.
    public let matchingCount: Int
    public let offset: Int

    public init(columns: [ColumnInfo], rows: [TableRow], totalCount: Int, matchingCount: Int, offset: Int) {
        self.columns = columns
        self.rows = rows
        self.totalCount = totalCount
        self.matchingCount = matchingCount
        self.offset = offset
    }
}

/// Problems with a filter, a sort or a rename, reported before any SQL runs.
public enum RowQueryError: Error, Equatable, Sendable, CustomStringConvertible {
    case unknownColumn(String)
    case invalidValue(column: String, value: String, expected: String)
    case operatorNotAllowed(column: String, op: String)
    case tableAlreadyExists(String)
    /// An "is any of" / "is none of" list longer than ``RowListSQL/maxValues``; refused before any SQL is built.
    case tooManyValues(column: String, count: Int, limit: Int)

    public var description: String {
        switch self {
        case let .tooManyValues(column, count, limit):
            "A filter on \(column) can list at most \(limit) values; this one lists \(count)."
        case let .unknownColumn(name): "There is no column named “\(name)”."
        case let .invalidValue(column, value, expected): "“\(value)” is not \(expected) (filter on \(column))."
        case let .operatorNotAllowed(column, op): "“\(op)” does not apply to \(column)."
        case let .tableAlreadyExists(name): "A table named “\(name)” already exists."
        }
    }
}

// MARK: - Async API

public extension UserTables {
    /// Every column of `table` from `PRAGMA table_xinfo` (which, unlike `table_info`, lists generated columns).
    func schema(of table: String) async throws -> [ColumnInfo] {
        try await database.read { db in try UserTables.schema(of: table, db: db) }
    }

    /// The overview table: ``listTables()`` plus first and last write per table.
    func overview() async throws -> [UserTableSummary] {
        try await database.read { db in try UserTables.overview(db: db) }
    }

    /// One page of `table`, filtered, searched and sorted; `now` anchors "last 24 h" / "last 7 d".
    func rows(
        in table: String,
        query: RowQuery = RowQuery(),
        page: PageRequest = PageRequest(),
        now: Date = Date()
    ) async throws -> RowPage {
        try await database.read { db in try UserTables.rows(in: table, query: query, page: page, now: now, db: db) }
    }

    /// ``rows(in:query:page:now:)`` without a search.
    func rows(in table: String, filters: [RowFilter], sort: [RowSort], page: PageRequest) async throws -> RowPage {
        try await rows(in: table, query: RowQuery(filters: filters, sort: sort), page: page)
    }

    /// Deletes the rows with these ids and returns how many went.
    @discardableResult
    func deleteRows(ids: [Int64], in table: String) async throws -> Int {
        try await database.writeUserTables { db in try UserTables.deleteRows(ids: ids, in: table, db: db) }
    }

    /// Renames `user_<old>` to `user_<new>` and renames its indexes to match.
    func renameTable(_ name: String, to newName: String) async throws {
        try await database.writeUserTables { db in try UserTables.renameTable(name, to: newName, db: db) }
    }

    /// CSV of the rows `query` matches (every row when `nil`), in its sort order (DESIGN §10 "Export").
    func exportCSV(table: String, query: RowQuery? = nil, now: Date = Date()) async throws -> String {
        try await database.read { db in try UserTables.exportCSV(table: table, query: query, now: now, db: db) }
    }

    /// A pretty JSON array of `{ id, created_at, updated_at, data }` for the rows `query` matches.
    func exportJSON(table: String, query: RowQuery? = nil, now: Date = Date()) async throws -> String {
        try await database.read { db in try UserTables.exportJSON(table: table, query: query, now: now, db: db) }
    }
}

// MARK: - Transaction-scoped primitives

public extension UserTables {
    /// ``schema(of:)`` inside a caller-owned transaction.
    static func schema(of table: String, db: Database) throws -> [ColumnInfo] {
        let physical = try physicalName(of: table)
        guard try db.tableExists(physical.rawValue) else { throw UserTableError.tableNotFound(table) }
        let rows = try Row.fetchAll(db, sql: "PRAGMA table_xinfo(\(physical.quoted))")
        return try rows.compactMap { row in
            guard let name = row["name"] as String? else { return nil }
            let declared = (row["type"] as String?) ?? ""
            let hidden = (row["hidden"] as Int?) ?? 0
            let generated = hidden == 2 || hidden == 3
            return try ColumnInfo(
                name: name,
                declaredType: declared,
                type: logicalType(name: name, declared: declared, generated: generated, table: physical, db: db),
                isGenerated: generated,
                isPrimaryKey: ((row["pk"] as Int?) ?? 0) > 0
            )
        }
    }

    /// ``overview()`` inside a caller-owned transaction.
    static func overview(db: Database) throws -> [UserTableSummary] {
        try listTables(db: db).map { info in
            let physical = try physicalName(of: info.name)
            let row = try Row.fetchOne(
                db, sql: "SELECT MIN(created_at) AS first, MAX(updated_at) AS last FROM \(physical.quoted)"
            )
            let first = (row?["first"] as String?).flatMap(StoreTimestamp.date(from:))
            let last = (row?["last"] as String?).flatMap(StoreTimestamp.date(from:))
            return UserTableSummary(info: info, createdAt: first, lastWriteAt: last)
        }
    }

    /// ``rows(in:query:page:now:)`` inside a caller-owned transaction.
    static func rows(
        in table: String, query: RowQuery, page: PageRequest, now: Date, db: Database
    ) throws -> RowPage {
        let physical = try physicalName(of: table)
        let columns = try schema(of: table, db: db)
        let whereClause = try whereSQL(query, columns: columns, now: now)
        let total = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(physical.quoted)") ?? 0
        let matching = try query.isUnfiltered ? total : count(physical, whereClause, db: db)
        let selection = try columns.map { try SQLIdentifier($0.name).quoted }.joined(separator: ", ")
        let request = try SQL(sql: "SELECT \(selection) FROM \(physical.quoted)") + whereClause
            + orderSQL(query.sort, columns: columns)
            + SQL(sql: " LIMIT ? OFFSET ?", arguments: [page.limit, page.offset])
        let (sql, arguments) = try request.build(db)
        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments).map { row in
            TableRow(
                id: (row["id"] as Int64?) ?? 0,
                values: columns.indices.map { jsonValue(row[$0], as: columns[$0].type) }
            )
        }
        return RowPage(columns: columns, rows: rows, totalCount: total, matchingCount: matching, offset: page.offset)
    }

    /// ``deleteRows(ids:in:)`` inside a caller-owned transaction.
    @discardableResult
    static func deleteRows(ids: [Int64], in table: String, db: Database) throws -> Int {
        let physical = try physicalName(of: table)
        guard try db.tableExists(physical.rawValue) else { throw UserTableError.tableNotFound(table) }
        guard !ids.isEmpty else { return 0 }
        var deleted = 0
        // Chunked so a 500-row selection never approaches SQLite's bound-parameter limit.
        for chunk in stride(from: 0, to: ids.count, by: 500).map({ Array(ids[$0 ..< min($0 + 500, ids.count)]) }) {
            let marks = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
            try db.execute(
                sql: "DELETE FROM \(physical.quoted) WHERE id IN (\(marks))",
                arguments: StatementArguments(chunk)
            )
            deleted += db.changesCount
        }
        return deleted
    }

    /// ``renameTable(_:to:)`` inside a caller-owned transaction.
    ///
    /// SQLite has no `ALTER INDEX … RENAME`, so each `idx_user_<old>_<column>` and `user_<old>_…_key` index is
    /// dropped and recreated under the new prefix; otherwise a later table reusing the old name would collide.
    static func renameTable(_ name: String, to newName: String, db: Database) throws {
        let old = try physicalName(of: name)
        let new = try physicalName(of: newName)
        guard try db.tableExists(old.rawValue) else { throw UserTableError.tableNotFound(name) }
        guard old != new else { return }
        guard try !db.tableExists(new.rawValue) else { throw RowQueryError.tableAlreadyExists(newName) }
        try db.execute(sql: "ALTER TABLE \(old.quoted) RENAME TO \(new.quoted)")
        try renameMetadata(from: old.rawValue.dropFirst(tableNamePrefix.count).description, to: newName, db: db)
        for index in try db.indexes(on: new.rawValue) {
            let renamed: String
            if index.name.hasPrefix("idx_\(old.rawValue)_") {
                renamed = "idx_\(new.rawValue)_" + index.name.dropFirst("idx_\(old.rawValue)_".count)
            } else if index.name.hasPrefix("\(old.rawValue)_"), index.name.hasSuffix("_key") {
                renamed = "\(new.rawValue)_" + index.name.dropFirst("\(old.rawValue)_".count)
            } else {
                continue
            }
            let oldIndex = try SQLIdentifier(composite: index.name)
            let newIndex = try SQLIdentifier(composite: renamed)
            let columns = try index.columns.map { try SQLIdentifier($0).quoted }.joined(separator: ", ")
            try db.execute(sql: "DROP INDEX \(oldIndex.quoted)")
            try db.execute(sql: """
            CREATE \(index.isUnique ? "UNIQUE " : "")INDEX \(newIndex.quoted) ON \(new.quoted)(\(columns))
            """)
        }
    }
}

// MARK: - SQL building

extension UserTables {
    /// The logical type of a column: the four built-ins are fixed; a `TEXT` generated column whose stored values
    /// all parse as ISO-8601 reads as `datetime` (columns without a `meta_user_table_columns` row).
    static func logicalType(
        name: String, declared: String, generated: Bool, table: SQLIdentifier, db: Database
    ) throws -> ColumnType {
        guard generated else {
            switch name {
            case "id": return .number
            case "data": return .json
            case "created_at", "updated_at": return .datetime
            default: return .text
            }
        }
        let base = ColumnType.fromSQLiteType(declared)
        let recorded = try String.fetchOne(
            db,
            sql: "SELECT type FROM meta_user_table_columns WHERE \"table\" = ? AND name = ?",
            arguments: [String(table.rawValue.dropFirst(tableNamePrefix.count)), name]
        )
        if let recorded, let type = ColumnType(rawValue: recorded) {
            return type
        }
        guard base == .text else { return base }
        let column = try SQLIdentifier(name)
        let samples = try String.fetchAll(db, sql: """
        SELECT \(column.quoted) FROM \(table.quoted) WHERE \(column.quoted) IS NOT NULL LIMIT 20
        """)
        return !samples.isEmpty && samples.allSatisfy(TypeInference.isTimestamp) ? .datetime : .text
    }

    static func count(_ table: SQLIdentifier, _ whereClause: SQL, db: Database) throws -> Int {
        let (sql, arguments) = try (SQL(sql: "SELECT COUNT(*) FROM \(table.quoted)") + whereClause).build(db)
        return try Int.fetchOne(db, sql: sql, arguments: arguments) ?? 0
    }

    /// ` WHERE …` for the filters and search (all ANDed), or empty. Values are always bound parameters.
    static func whereSQL(_ query: RowQuery, columns: [ColumnInfo], now: Date) throws -> SQL {
        var conditions = try query.filters.map { filter -> SQL in
            guard let column = columns.first(where: { $0.name == filter.column }) else {
                throw RowQueryError.unknownColumn(filter.column)
            }
            return try condition(filter, column: column, now: now)
        }
        let term = query.search.trimmingCharacters(in: .whitespaces)
        if !term.isEmpty {
            conditions.append(SQL(
                // Unicode case folding on both sides (`sereno_lower` is Swift's `lowercased()`), as the in-memory
                // tables search: SQLite's `lower` folds ASCII only, so "É" found nothing even in "É".
                sql: "(instr(\(RowListSQL.Functions.lower)(data), ?) > 0 OR instr(created_at, ?) > 0"
                    + " OR CAST(id AS TEXT) = ?)",
                arguments: [term.lowercased(), term, term]
            ))
        }
        guard !conditions.isEmpty else { return SQL(sql: "") }
        return SQL(sql: " WHERE ") + conditions.joined(separator: " AND ")
    }

    /// ` ORDER BY …, id` — `id` last so paging is stable when sort keys tie.
    static func orderSQL(_ sort: [RowSort], columns: [ColumnInfo]) throws -> SQL {
        let names = Set(columns.map(\.name))
        var terms = try sort.map { key -> String in
            guard names.contains(key.column) else { throw RowQueryError.unknownColumn(key.column) }
            return try "\(SQLIdentifier(key.column).quoted) \(key.ascending ? "ASC" : "DESC")"
        }
        if !sort.contains(where: { $0.column == "id" }) {
            terms.append("\"id\" ASC")
        }
        return SQL(sql: " ORDER BY " + terms.joined(separator: ", "))
    }

    /// One filter as SQL over its column (DESIGN §10 "operators per column type").
    static func condition(_ filter: RowFilter, column: ColumnInfo, now: Date) throws -> SQL {
        guard RowFilter.Operator.operators(for: column.type).contains(filter.op) else {
            throw RowQueryError.operatorNotAllowed(column: column.name, op: filter.op.label)
        }
        let col = try SQLIdentifier(column.name).quoted
        if filter.op.isListOrDayOperator {
            let (sql, arguments) = try RowListSQL.condition(
                filter, expression: col, type: column.type, column: column.name, now: now
            )
            return SQL(sql: sql, arguments: StatementArguments(arguments.map(\.databaseValue)))
        }
        switch column.type {
        case .text: return textCondition(filter, col: col)
        case .number: return try numberCondition(filter, col: col, column: column.name)
        case .datetime: return try datetimeCondition(filter, col: col, column: column.name, now: now)
        case .boolean: return SQL(sql: "\(col) = \(filter.op == .isTrue ? 1 : 0)")
        case .json:
            let key = filter.value.replacingOccurrences(of: "\"", with: "")
            return SQL(sql: "json_type(\(col), ?) IS NOT NULL", arguments: ["$.\"\(key)\""])
        }
    }

    static func textCondition(_ filter: RowFilter, col: String) -> SQL {
        switch filter.op {
        case .notEquals: SQL(sql: "(\(col) IS NULL OR \(col) <> ?)", arguments: [filter.value])
        case .contains: SQL(sql: "\(col) LIKE ? ESCAPE '\\'", arguments: ["%\(likeEscaped(filter.value))%"])
        case .startsWith: SQL(sql: "\(col) LIKE ? ESCAPE '\\'", arguments: ["\(likeEscaped(filter.value))%"])
        case .isEmpty: SQL(sql: "(\(col) IS NULL OR \(col) = '')")
        case .isNotEmpty: SQL(sql: "(\(col) IS NOT NULL AND \(col) <> '')")
        default: SQL(sql: "\(col) = ?", arguments: [filter.value])
        }
    }

    static func numberCondition(_ filter: RowFilter, col: String, column: String) throws -> SQL {
        let value = try number(filter.value, column: column)
        guard filter.op != .between else {
            let other = try number(filter.secondValue, column: column)
            return SQL(sql: "\(col) BETWEEN ? AND ?", arguments: [min(value, other), max(value, other)])
        }
        let symbol = [.ne: "<>", .gt: ">", .ge: ">=", .lt: "<", .le: "<="][filter.op] ?? "="
        return SQL(sql: "\(col) \(symbol) ?", arguments: [value])
    }

    static func datetimeCondition(_ filter: RowFilter, col: String, column: String, now: Date) throws -> SQL {
        switch filter.op {
        case .last24Hours, .last7Days:
            let span: TimeInterval = filter.op == .last24Hours ? 86400 : 7 * 86400
            return SQL(sql: "\(col) >= ?", arguments: [StoreTimestamp.string(from: now.addingTimeInterval(-span))])
        default:
            // "before", "after", "between": a bare date is a local day, a timestamp an instant (RowListSQL).
            let (sql, arguments) = try RowListSQL.dateCondition(filter, expression: col, column: column)
            return SQL(sql: sql, arguments: StatementArguments(arguments.map(\.databaseValue)))
        }
    }

    static func likeEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    static func number(_ text: String, column: String) throws -> Double {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)), value.isFinite else {
            throw RowQueryError.invalidValue(column: column, value: text, expected: "a number")
        }
        return value
    }

    /// A stored value as JSON for the grid: `data` parses, booleans become `true`/`false`.
    static func jsonValue(_ value: DatabaseValue, as type: ColumnType) -> JSONValue {
        switch value.storage {
        case .null: return .null
        case let .int64(number): return type == .boolean ? .bool(number != 0) : .number(Double(number))
        case let .double(number): return type == .boolean ? .bool(number != 0) : .number(number)
        case let .string(text):
            guard type == .json else { return .string(text) }
            return (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .string(text)
        case let .blob(data): return .string(data.base64EncodedString())
        }
    }
}

// MARK: - Query mode

/// A value bound to a `?` in a query-mode statement; GRDB stays inside FlowStore.
public enum QueryArgument: Sendable, Hashable {
    case text(String)
    case number(Double)
    /// An integer bound as an INTEGER: exact past 2^53, where a `Double` would round.
    case integer(Int64)

    var databaseValue: DatabaseValue {
        switch self {
        case let .text(text): text.databaseValue
        case let .number(number): number.databaseValue
        case let .integer(integer): integer.databaseValue
        }
    }
}

/// The result of a query-mode statement (DESIGN §10 "Query mode").
public struct QueryResult: Sendable, Hashable {
    /// A result column and the type inferred from its first non-null value.
    public struct Column: Sendable, Hashable {
        public let name: String
        public let type: ColumnType

        public init(name: String, type: ColumnType) {
            self.name = name
            self.type = type
        }
    }

    public let columns: [Column]
    public let rows: [[JSONValue]]
    /// More rows existed than the cap; only the first `limit` are here.
    public let isTruncated: Bool
    /// Preparation plus stepping, as measured around the read.
    public let duration: Duration
    /// What the statement reads, from the region the allowlist checks: `user_*` names, and for a built-in view the
    /// view plus the tables behind it (`builtin_device_events`: `device_state_log`, `devices_cache`;
    /// `builtin_flow_runs` / `builtin_flows`: `runs`, `action_executions`, `flows`, `actions`; ADR 0031 §3, §6).
    /// `homes`, behind all three views since v013, is left out (``UserTables/unreportedTables``).
    public let tablesRead: Set<String>
    /// The named parameters the prepared statement uses (`:from`, `:to`, `:bucket_seconds`), when it ran with
    /// ``PanelQueryParameters``; empty otherwise (ADR 0031 §3 wave 2, D-119).
    public let parameterNames: Set<String>

    public init(
        columns: [Column], rows: [[JSONValue]], isTruncated: Bool, duration: Duration, tablesRead: Set<String> = [],
        parameterNames: Set<String> = []
    ) {
        self.columns = columns
        self.rows = rows
        self.isTruncated = isTruncated
        self.duration = duration
        self.tablesRead = tablesRead
        self.parameterNames = parameterNames
    }

    /// The statement names `:from` or `:to`, so it follows the dashboard's time range (D-119).
    public var usesTimeRange: Bool {
        parameterNames.contains(":from") || parameterNames.contains(":to")
    }
}

/// Why a query-mode statement was refused or failed; `message` is SQLite's own wording when SQLite produced it.
public struct QueryError: Error, Sendable, Hashable, CustomStringConvertible {
    public enum Kind: Sendable, Hashable {
        /// Empty, or only comments.
        case empty
        /// Not a `SELECT`/`WITH` statement, or it writes.
        case notReadOnly
        /// More than one statement.
        case multipleStatements
        /// Reads a table that is not a `user_*` table.
        case forbiddenTable(String)
        /// SQLite rejected or failed the statement.
        case sqlite
        /// Interrupted past the deadline of ``UserTables/query(sql:arguments:limit:deadline:)`` (ADR 0031 §3).
        case timedOut(Duration)
        /// A panel query names a parameter other than `:from`, `:to` and `:bucket_seconds` (D-119).
        case unknownParameter(String)
    }

    public let kind: Kind
    public let message: String
    /// The UTF-8 byte offset SQLite reported for the error (`sqlite3_error_offset`), when it has one.
    public let offset: Int?

    public init(kind: Kind, message: String, offset: Int? = nil) {
        self.kind = kind
        self.message = message
        self.offset = offset
    }

    public var description: String {
        message
    }
}

public extension UserTables {
    /// The default and maximum number of rows query mode returns.
    static let defaultQueryLimit = 1000

    /// Runs one read-only `SELECT`/`WITH` statement against the `user_*` tables (DESIGN §10 "Query mode").
    ///
    /// The guard, in order: the text starts with `SELECT` or `WITH`; GRDB compiles exactly one statement;
    /// `sqlite3_stmt_readonly` says it writes nothing; every table the SQLite authorizer reports the statement
    /// reading (GRDB's `Statement.databaseRegion`) is a `user_*` table — engine tables, `sqlite_*` and the
    /// `pragma_*`/`dbstat` table-valued functions are refused; and it runs inside `Database.readOnly`
    /// (`PRAGMA query_only = 1`), on a pool's read-only reader connection when the database is a file.
    func query(sql: String, limit: Int = UserTables.defaultQueryLimit) async throws -> QueryResult {
        try await query(sql: sql, arguments: [], limit: limit)
    }

    /// ``query(sql:limit:)`` with `?` placeholders bound from `arguments`, in order. Values reach SQLite only
    /// this way; callers never splice user text into `sql`.
    func query(
        sql: String, arguments: [QueryArgument], limit: Int = UserTables.defaultQueryLimit
    ) async throws -> QueryResult {
        let limit = min(max(1, limit), Self.defaultQueryLimit)
        return try await database.read { db in
            try db.readOnly { try UserTables.query(sql: sql, arguments: arguments, limit: limit, db: db) }
        }
    }
}

extension UserTables {
    /// The read-only views the Data tab's "Built-in" group shows (D-57; the two run views, note 2026-11-15).
    public static let builtinViews = ["builtin_device_events", "builtin_flow_runs", "builtin_flows"]

    /// The tables behind `builtin_device_events`; a query on the view reports these in its region, and a statement
    /// may also name them.
    static let builtinViewTables = ["device_state_log", "devices_cache"]

    /// The tables behind `builtin_flow_runs` and `builtin_flows`, and `homes` (behind all three views, ADR 0041 §7):
    /// admitted in the region only when read through those views (``checkViewOnlyTables(sql:tablesRead:db:)``),
    /// never named by the statement.
    static let viewOnlyTables = V013Homes.Sources().all

    /// Tables a query may read (through a view) that ``QueryResult/tablesRead`` leaves out: `homes` is a name lookup
    /// behind every built-in view, and a panel refreshes on the log or the runs, not on a home's rename (ADR 0041
    /// §7). The guard still sees them.
    static let unreportedTables: Set<String> = ["homes"]

    /// Eponymous virtual tables that expose engine data or schema; `json_each`/`json_tree` stay allowed.
    static let forbiddenFunctionTables = [
        "sqlite_master", "sqlite_schema", "sqlite_temp_master", "sqlite_temp_schema", "sqlite_sequence",
        "sqlite_stat1", "sqlite_stat4", "sqlite_dbpage", "sqlite_stmt", "dbstat", "grdb_migrations",
        "pragma_table_info", "pragma_table_xinfo", "pragma_table_list", "pragma_index_list", "pragma_index_info",
        "pragma_index_xinfo", "pragma_foreign_key_list", "pragma_database_list", "pragma_function_list",
        "pragma_module_list", "pragma_pragma_list", "pragma_compile_options", "pragma_collation_list",
    ]

    static func query(
        sql: String, arguments: [QueryArgument] = [], parameters: PanelQueryParameters? = nil, limit: Int,
        deadline: Duration? = nil, db: Database
    ) throws -> QueryResult {
        let (start, bound) = (ContinuousClock.now, deadline.map(QueryDeadline.init))
        let keyword = leadingKeyword(of: sql)
        guard let keyword else { throw QueryError(kind: .empty, message: "Type a SELECT query.") }
        guard keyword == "SELECT" || keyword == "WITH" else {
            throw QueryError(kind: .notReadOnly, message: "Only SELECT queries can run here; \(keyword) is not one.")
        }
        let statement: Statement
        do {
            statement = try db.makeStatement(sql: sql)
        } catch let error as DatabaseError {
            if error.resultCode == .SQLITE_MISUSE, error.message?.hasPrefix("Multiple statements") == true {
                throw QueryError(kind: .multipleStatements, message: "Run one statement at a time.")
            }
            throw sqliteError(error, db: db)
        }
        guard statement.isReadonly else {
            throw QueryError(kind: .notReadOnly, message: "Only read-only SELECT queries can run here.")
        }
        let tablesRead = try checkTables(read: statement.databaseRegion, db: db)
        try checkViewOnlyTables(sql: sql, tablesRead: tablesRead, db: db)
        let parameterNames = try bind(statement, arguments: arguments, parameters: parameters)
        var rows: [[JSONValue]] = []
        var truncated = false
        do {
            try QueryDeadline.run(bound, db: db) {
                let cursor = try Row.fetchCursor(statement)
                while let row = try cursor.next() {
                    guard rows.count < limit else {
                        truncated = true
                        break
                    }
                    rows.append(row.databaseValues.map { queryValue($0) })
                }
            }
        } catch let error as DatabaseError {
            throw sqliteError(error, db: db)
        }
        let columns = statement.columnNames.enumerated().map { index, name in
            QueryResult.Column(name: name, type: inferredType(rows.lazy.map { $0[index] }))
        }
        return QueryResult(
            columns: columns, rows: rows, isTruncated: truncated, duration: ContinuousClock.now - start,
            tablesRead: tablesRead.subtracting(unreportedTables), parameterNames: parameterNames
        )
    }

    /// Binds the positional `arguments` (query mode) or, for a panel, the named `parameters`; returns the names
    /// the statement used.
    static func bind(
        _ statement: Statement, arguments: [QueryArgument], parameters: PanelQueryParameters?
    ) throws -> Set<String> {
        do {
            guard let parameters else {
                try statement.setArguments(StatementArguments(arguments.map(\.databaseValue)))
                return []
            }
            let named = try namedArguments(for: statement, parameters)
            try statement.setArguments(named.arguments)
            return named.names
        } catch let error as QueryError {
            throw error
        } catch {
            throw QueryError(kind: .sqlite, message: "The query takes a different number of values than it was given.")
        }
    }

    /// Refuses a statement that reads any table other than a `user_*` one or the tables behind a built-in view.
    ///
    /// GRDB's `DatabaseRegion` reports a view and the tables it reads, so the allowlist names the tables behind
    /// the built-in views (D-57) as well as the views; the run views' tables get a column check here and a second
    /// compile in query mode. Returns the admitted names the region reads (``QueryResult/tablesRead``), probed per
    /// schema table since `DatabaseRegion` has no public table list.
    static func checkTables(read region: DatabaseRegion, db: Database) throws -> Set<String> {
        guard !region.isFullDatabase else {
            throw QueryError(kind: .forbiddenTable("*"), message: forbiddenTableMessage)
        }
        let admitted = Set(builtinViews + builtinViewTables + viewOnlyTables)
        let schema = try Row.fetchAll(db, sql: """
        SELECT name, name LIKE 'user\\_%' ESCAPE '\\' AS is_user FROM sqlite_master WHERE type IN ('table', 'view')
        """).map { (name: $0["name"] as String, isUser: $0["is_user"] as Bool) }
        let engineTables = schema.filter { !$0.isUser && !admitted.contains($0.name) }.map(\.name)
        // Every `pragma_<name>` table-valued function SQLite has, not a hand-kept list: a prefix refusal, as
        // `DashboardSQL.access` does. `sqlite_*` tables not in the schema are in `forbiddenFunctionTables`.
        let pragmaFunctions = try String.fetchAll(db, sql: "SELECT 'pragma_' || name FROM pragma_pragma_list")
        for name in engineTables + forbiddenFunctionTables + pragmaFunctions
            where region.isModified(byEventsOfKind: .delete(tableName: name))
        {
            throw QueryError(
                kind: .forbiddenTable(name),
                message: "\(Self.forbiddenTableMessage.dropLast()); “\(name)” is not one."
            )
        }
        try checkViewOnlyColumns(read: region, db: db)
        return Set(schema.map(\.name).filter { region.isModified(byEventsOfKind: .delete(tableName: $0)) })
    }

    static let forbiddenTableMessage = "Queries can read only user tables (user_*) and the built-in views."

    /// The first keyword after whitespace and `--`/`/* */` comments, upper-cased; `nil` when there is none.
    static func leadingKeyword(of sql: String) -> String? {
        var rest = Substring(sql)
        while true {
            rest = rest.drop { $0.isWhitespace }
            if rest.hasPrefix("--") {
                rest = rest.drop { $0 != "\n" }
            } else if rest.hasPrefix("/*") {
                guard let end = rest.range(of: "*/") else { return nil }
                rest = rest[end.upperBound...]
            } else {
                break
            }
        }
        let word = rest.prefix { $0.isLetter }
        return word.isEmpty ? nil : word.uppercased()
    }

    /// SQLite's message and, when it has one, the byte offset of the error in the statement.
    static func sqliteError(_ error: DatabaseError, db: Database) -> QueryError {
        var offset: Int?
        if let connection = db.sqliteConnection {
            let reported = Int(sqlite3_error_offset(connection))
            offset = reported >= 0 ? reported : nil
        }
        return QueryError(kind: .sqlite, message: error.message ?? error.description, offset: offset)
    }

    /// A result cell: text that holds a JSON object or array is parsed so the grid shows it as JSON.
    static func queryValue(_ value: DatabaseValue) -> JSONValue {
        if case let .string(text) = value.storage, let first = text.first, first == "{" || first == "[",
           let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        {
            return parsed
        }
        return jsonValue(value, as: .text)
    }

    /// The type of a result column, from its first non-null value.
    static func inferredType(_ values: some Sequence<JSONValue>) -> ColumnType {
        for value in values {
            switch value {
            case .null: continue
            case .number: return .number
            case .bool: return .boolean
            case let .string(text): return TypeInference.isTimestamp(text) ? .datetime : .text
            case .array, .object: return .json
            }
        }
        return .text
    }
}
