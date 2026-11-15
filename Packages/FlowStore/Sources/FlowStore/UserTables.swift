// UserTables — the Store action's `user_<name>` tables and their generated columns (PRD §9.3, DESIGN §10, D-33).
import FlowEngine
import Foundation
import GRDB
import os

/// The type a user declares for a column of a Store-action table (PRD §9.3, DESIGN §10).
public enum ColumnType: String, Codable, Sendable, CaseIterable {
    /// Free text. SQLite affinity `TEXT`.
    case text
    /// A floating-point or integer number. SQLite affinity `REAL`.
    case number
    /// `0` or `1`, the SQLite boolean convention. SQLite affinity `INTEGER`.
    case boolean
    /// An ISO-8601 timestamp string. SQLite affinity `TEXT`, matching the engine tables' timestamp format.
    case datetime
    /// Nested JSON that stays inside `data`. No generated column, so no affinity.
    case json

    /// The SQLite affinity used to declare the generated column, or `nil` for ``json``, which gets none.
    ///
    /// `datetime` deliberately shares `TEXT` with `text`: ISO-8601 strings sort correctly as text and are
    /// accepted by SQLite's `date()`/`datetime()` functions, whereas a `NUMERIC`-affinity declaration would
    /// invite silent coercion of values that happen to look numeric.
    public var sqliteAffinity: String? {
        switch self {
        case .text, .datetime: "TEXT"
        case .number: "REAL"
        case .boolean: "INTEGER"
        case .json: nil
        }
    }

    /// The best `ColumnType` for a declared SQLite type read back from `PRAGMA table_xinfo`.
    ///
    /// - Note: lossy by construction. ``text`` and ``datetime`` both declare `TEXT`, so a promoted timestamp
    ///   column reads back as ``text``. Recovering the distinction needs column metadata the v001 schema does
    ///   not store; see the FlowStore report's "Decisions needed".
    static func fromSQLiteType(_ declaredType: String) -> ColumnType {
        switch declaredType.uppercased() {
        case "REAL": .number
        case "INTEGER": .boolean
        default: .text
        }
    }
}

/// A column the user asked for by name and type, extracted from `data` (PRD §9.3, DESIGN §10).
public struct DeclaredColumn: Sendable, Hashable, Codable {
    /// The top-level key inside `data` this column reads, and the column's own name.
    public let name: String

    /// The declared type, which fixes the generated column's SQLite affinity.
    public let type: ColumnType

    /// Creates a declaration. The name is not validated here; ``UserTables`` validates it before any SQL runs.
    public init(name: String, type: ColumnType) {
        self.name = name
        self.type = type
    }
}

/// One row of the Data tab's overview table (PRD §9.3, DESIGN §10).
public struct UserTableInfo: Sendable, Hashable {
    /// The user-facing name, without the internal `user_` prefix.
    public let name: String

    /// Number of rows currently stored.
    public let rowCount: Int

    /// The generated columns this table has, in `PRAGMA table_xinfo` order. Columns declared at creation and
    /// columns added later by "Promote to column" are indistinguishable — promotion produces the same DDL.
    public let declaredColumns: [DeclaredColumn]

    /// Bytes the table and its indexes occupy on disk, from SQLite's `dbstat` virtual table; `nil` when the
    /// linked SQLite build does not provide `dbstat`.
    public let sizeBytes: Int64?

    /// When the table was created, from `meta_user_tables`; `nil` for a table with no metadata row.
    public let createdAt: Date?

    /// Creates an overview row.
    public init(
        name: String,
        rowCount: Int,
        declaredColumns: [DeclaredColumn],
        sizeBytes: Int64?,
        createdAt: Date? = nil
    ) {
        self.createdAt = createdAt
        self.name = name
        self.rowCount = rowCount
        self.declaredColumns = declaredColumns
        self.sizeBytes = sizeBytes
    }
}

/// Create, inspect and write the Store action's user tables (PRD §9.3, DESIGN §10, D-33).
///
/// A user table called `readings` is physically `user_readings`; the prefix is added and stripped here and
/// never appears in the public API, so nothing above FlowStore has to know about it.
///
/// Every table is `(id INTEGER PRIMARY KEY AUTOINCREMENT, data TEXT NOT NULL CHECK (json_valid(data)),
/// created_at TEXT, updated_at TEXT)`. Each declared non-JSON column becomes a `VIRTUAL` generated column
/// over `json_extract(data, '$.<name>')` plus an index, so filtering and sorting on it is an index seek while
/// the row itself stays a single JSON document that undeclared keys can keep growing into.
public struct UserTables: Sendable {
    /// The database these tables live in.
    public let database: AppDatabase

    /// The prefix that separates user tables from engine tables in `sqlite_master`.
    public static let tableNamePrefix = "user_"

    /// Column names a declared column may not use: the four every user table already has, plus SQLite's
    /// rowid aliases (`rowid`, `oid`, `_rowid_`), which a user column would silently shadow.
    public static let reservedColumnNames: Set<String> = [
        "id", "data", "created_at", "updated_at", "rowid", "oid", "_rowid_",
    ]

    /// SQLite expression used for `created_at`/`updated_at` defaults: ISO-8601 with milliseconds, UTC.
    static let timestampDefault = "(strftime('%Y-%m-%dT%H:%M:%fZ','now'))"

    /// Binds this API to a database.
    public init(database: AppDatabase) {
        self.database = database
    }
}

// MARK: - Async API

public extension UserTables {
    /// Creates `user_<name>` with a generated, indexed column for each non-JSON declared column (PRD §9.3).
    ///
    /// - Throws: ``UserTableError/invalidIdentifier(_:)`` or ``UserTableError/reservedColumnName(_:)`` before
    ///   any SQL runs; a GRDB `DatabaseError` if a table of that name already exists.
    func createTable(_ name: String, columns: [DeclaredColumn]) async throws {
        try await database.writeUserTables { db in
            try UserTables.createTable(name, columns: columns, db: db)
        }
    }

    /// Adds a generated, indexed column for `name` to an existing table — "Promote to column" (DESIGN §10).
    ///
    /// The data stays where it is: the column is computed from `data`, so existing rows become queryable
    /// through it immediately and no rewrite happens.
    func promoteColumn(_ name: String, type: ColumnType, in table: String) async throws {
        try await database.writeUserTables { db in
            try UserTables.promoteColumn(name, type: type, in: table, db: db)
        }
    }

    /// Appends one row and returns its `id` (PRD §9.3).
    ///
    /// - Parameter row: must be a JSON object; its keys become the row's top-level fields.
    /// - Note: the Store action's `upsert` mode is ``upsert(_:into:keyFields:)`` (`UserTables+Upsert.swift`).
    @discardableResult
    func insert(_ row: JSONValue, into table: String) async throws -> Int64 {
        try await database.writeUserTables { db in
            try UserTables.insert(row, into: table, db: db)
        }
    }

    /// Appends every row in one transaction, exactly as ``insert(_:into:)`` would one by one, and returns the
    /// count (D-74). Refuses more than ``bulkInsertRowLimit`` rows; any row that is not an object rolls back all.
    @discardableResult
    func insert(rows: [JSONValue], into table: String) async throws -> Int {
        try await database.writeUserTables { db in
            try UserTables.insert(rows: rows, into: table, db: db)
        }
    }

    /// Every user table, for the Data tab overview (DESIGN §10).
    func listTables() async throws -> [UserTableInfo] {
        try await database.read { db in
            try UserTables.listTables(db: db)
        }
    }

    /// Drops `user_<name>` and its indexes.
    ///
    /// - Throws: ``UserTableError/tableNotFound(_:)`` if there is no such table.
    func dropTable(_ name: String) async throws {
        try await database.writeUserTables { db in
            try UserTables.dropTable(name, db: db)
        }
    }
}

// MARK: - Transaction-scoped primitives

public extension UserTables {
    /// ``createTable(_:columns:)`` inside a caller-owned transaction.
    static func createTable(_ name: String, columns: [DeclaredColumn], db: Database) throws {
        let table = try physicalName(of: name)
        let declared = try validated(columns, table: name)
        try db.execute(sql: """
        CREATE TABLE \(table.quoted) (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            data TEXT NOT NULL CHECK (json_valid(data)),
            created_at TEXT NOT NULL DEFAULT \(timestampDefault),
            updated_at TEXT NOT NULL DEFAULT \(timestampDefault)
        )
        """)
        let now = StoreTimestamp.string(from: Date())
        try db.execute(
            sql: "INSERT INTO meta_user_tables (\"table\", created_at) VALUES (?, ?)",
            arguments: [name, now]
        )
        for column in declared {
            try addGeneratedColumn(column.name, type: column.type, to: table, db: db)
            try recordColumn(column.name.rawValue, type: column.type, table: name, now: now, db: db)
        }
    }

    /// ``promoteColumn(_:type:in:)`` inside a caller-owned transaction.
    static func promoteColumn(_ name: String, type: ColumnType, in table: String, db: Database) throws {
        let physical = try physicalName(of: table)
        let column = try SQLIdentifier(name)
        guard reservedColumnNames.contains(column.rawValue) == false else {
            throw UserTableError.reservedColumnName(name)
        }
        guard type != .json else { throw UserTableError.jsonColumnCannotBePromoted(name) }
        guard try db.tableExists(physical.rawValue) else { throw UserTableError.tableNotFound(table) }
        guard try existingColumnNames(of: physical, db: db).contains(column.rawValue) == false else {
            throw UserTableError.columnAlreadyExists(table: table, column: name)
        }
        try addGeneratedColumn(column, type: type, to: physical, db: db)
        try recordColumn(
            column.rawValue, type: type, table: table, now: StoreTimestamp.string(from: Date()), db: db
        )
    }

    /// ``insert(_:into:)`` inside a caller-owned transaction.
    @discardableResult
    static func insert(_ row: JSONValue, into table: String, db: Database) throws -> Int64 {
        let physical = try physicalName(of: table)
        guard row.objectValue != nil else { throw UserTableError.rowIsNotAnObject(row.typeName) }
        guard try db.tableExists(physical.rawValue) else { throw UserTableError.tableNotFound(table) }
        // The row is a bound parameter; only the validated table name is spliced into the statement.
        try db.execute(sql: "INSERT INTO \(physical.quoted) (data) VALUES (?)", arguments: [row.description])
        return db.lastInsertedRowID
    }

    /// ``insert(rows:into:)`` inside a caller-owned transaction: the single-row statement, prepared once, so the
    /// generated columns follow `data` exactly as for a Store action's row.
    @discardableResult
    static func insert(rows: [JSONValue], into table: String, db: Database) throws -> Int {
        guard rows.count <= bulkInsertRowLimit else {
            throw BulkInsertError.tooManyRows(count: rows.count, limit: bulkInsertRowLimit)
        }
        let physical = try physicalName(of: table)
        guard try db.tableExists(physical.rawValue) else { throw UserTableError.tableNotFound(table) }
        let statement = try db.makeStatement(sql: "INSERT INTO \(physical.quoted) (data) VALUES (?)")
        for (offset, row) in rows.enumerated() {
            guard row.objectValue != nil else {
                throw BulkInsertError.rowIsNotAnObject(row: offset + 1, type: row.typeName)
            }
            try statement.execute(arguments: [row.description])
        }
        return rows.count
    }

    /// ``listTables()`` inside a caller-owned transaction.
    static func listTables(db: Database) throws -> [UserTableInfo] {
        let physicalNames = try String.fetchAll(db, sql: """
        SELECT name FROM sqlite_master
        WHERE type = 'table' AND name LIKE 'user\\_%' ESCAPE '\\'
        ORDER BY name
        """)
        return try physicalNames.map { physicalName in
            let physical = try SQLIdentifier(physicalName)
            let rowCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(physical.quoted)") ?? 0
            let name = String(physicalName.dropFirst(tableNamePrefix.count))
            let created = try String.fetchOne(
                db, sql: "SELECT created_at FROM meta_user_tables WHERE \"table\" = ?", arguments: [name]
            )
            return try UserTableInfo(
                name: name,
                rowCount: rowCount,
                declaredColumns: declaredColumns(of: physical, db: db),
                sizeBytes: sizeBytes(of: physical, db: db),
                createdAt: created.flatMap(StoreTimestamp.date(from:))
            )
        }
    }

    /// ``dropTable(_:)`` inside a caller-owned transaction.
    static func dropTable(_ name: String, db: Database) throws {
        let physical = try physicalName(of: name)
        guard try db.tableExists(physical.rawValue) else { throw UserTableError.tableNotFound(name) }
        try db.execute(sql: "DROP TABLE \(physical.quoted)")
        try db.execute(sql: "DELETE FROM meta_user_table_columns WHERE \"table\" = ?", arguments: [name])
        try db.execute(sql: "DELETE FROM meta_user_tables WHERE \"table\" = ?", arguments: [name])
    }
}

// MARK: - Write transaction

extension AppDatabase {
    /// One write transaction over user tables; every user-table write (Store action, Data tab, import) uses it.
    ///
    /// GRDB caches schema introspection (`tableExists`, `indexes(on:)`) per connection and clears that cache when
    /// a DDL statement runs, never on rollback. A transaction that creates a table, grows a column or adds the
    /// upsert index and then throws would leave the writer connection believing the rolled-back schema exists.
    /// So when the transaction fails (in the body or at commit) the writer's schema cache is cleared before the
    /// error propagates. Pool readers need nothing: they never saw the uncommitted schema, and GRDB re-checks
    /// `PRAGMA schema_version` at the start of each read.
    func writeUserTables<T: Sendable>(_ updates: @Sendable (Database) throws -> T) async throws -> T {
        try await writer.writeWithoutTransaction { db in
            do {
                var result: T?
                try db.inTransaction {
                    result = try updates(db)
                    return .commit
                }
                guard let result else { throw DatabaseError(resultCode: .SQLITE_MISUSE) }
                return result
            } catch {
                db.clearSchemaCache()
                throw error
            }
        }
    }
}

// MARK: - Internals

/// The most generated (indexed) columns a user table grows or is created with on its own. SQLite stops at 2,000
/// columns, after which every Store into the table would fail; a row with thousands of distinct keys must not get
/// there. Keys past the cap stay in `data` and are queryable with `json_extract`. Columns declared on the Data
/// tab are not counted against it by design: the owner chose those.
let maxGeneratedColumns = 128

let columnCapLogger = Logger(subsystem: "com.jorgecastro.sereno", category: "FlowStore")

extension UserTables {
    /// `readings` → the validated identifier `user_readings`.
    static func physicalName(of name: String) throws -> SQLIdentifier {
        try SQLIdentifier(tableNamePrefix + SQLIdentifier(name).rawValue)
    }

    /// The index backing a generated column: `idx_user_<table>__<column>`. The parts are joined with `__`, which
    /// no table or column name contains, so `a`/`b_c` and `a_b`/`c` get different names. Indexes created before
    /// this (`idx_user_<table>_<column>`) keep their names: they are found by table, never by name, and only a
    /// name-for-name collision could have lost an index, which needs a second table that does not exist yet
    /// in any shipped database.
    static func indexName(table: SQLIdentifier, column: SQLIdentifier) throws -> SQLIdentifier {
        let separator = SQLIdentifier.compositeSeparator
        return try SQLIdentifier(composite: "idx_\(table.rawValue)\(separator)\(column.rawValue)")
    }

    /// Validates declared columns, rejecting bad names, reserved names and duplicates, before any SQL runs.
    static func validated(
        _ columns: [DeclaredColumn],
        table: String
    ) throws -> [(name: SQLIdentifier, type: ColumnType)] {
        var seen: Set<String> = []
        return try columns.compactMap { column in
            let identifier = try SQLIdentifier(column.name)
            guard reservedColumnNames.contains(identifier.rawValue) == false else {
                throw UserTableError.reservedColumnName(column.name)
            }
            guard seen.insert(identifier.rawValue).inserted else {
                throw UserTableError.columnAlreadyExists(table: table, column: column.name)
            }
            // A `json` column keeps its value nested in `data`; there is nothing to generate.
            return column.type == .json ? nil : (identifier, column.type)
        }
    }

    /// `ALTER TABLE … ADD COLUMN … GENERATED ALWAYS AS (json_extract(data, '$.<column>')) VIRTUAL` + index.
    ///
    /// `VIRTUAL` rather than `STORED` because SQLite only permits `ALTER TABLE ADD COLUMN` for virtual
    /// generated columns — which is exactly what makes "Promote to column" a cheap, in-place operation.
    /// The JSON path is a literal because SQLite allows no bind parameter in a generated-column expression;
    /// `column` has already been proved to be `^[a-z][a-z0-9_]*$`, so it cannot close the quote.
    static func addGeneratedColumn(
        _ column: SQLIdentifier,
        type: ColumnType,
        to table: SQLIdentifier,
        db: Database
    ) throws {
        guard let affinity = type.sqliteAffinity else { return }
        try db.execute(sql: """
        ALTER TABLE \(table.quoted) ADD COLUMN \(column.quoted) \(affinity) \
        GENERATED ALWAYS AS (json_extract(data, '$.\(column.rawValue)')) VIRTUAL
        """)
        let index = try indexName(table: table, column: column)
        try db.execute(sql: "CREATE INDEX \(index.quoted) ON \(table.quoted)(\(column.quoted))")
    }

    /// Every column name of `table`, generated columns included (`PRAGMA table_xinfo`).
    /// Grows `table` by one indexed generated column per top-level scalar key of `members` it does not have yet,
    /// so a key that was null in (or absent from) the first row becomes a column the first time a scalar arrives.
    ///
    /// The keys and their types follow the first-row rule exactly (``inferredColumns(from:)``: strings `text`,
    /// numbers `number`, booleans `boolean`; nulls, arrays, objects, reserved and invalid names skipped). Any
    /// existing column of that name — generated, declared from the Data tab or built in — wins and is never altered.
    /// The column's affinity is fixed by the first scalar seen; a later row of another type still stores its value
    /// in `data` and reads through the column under SQLite's affinity rules, as for first-row columns.
    ///
    /// `known` is the caller's cached column set; when it already covers every scalar key this returns it without
    /// touching the schema. Otherwise it reads `PRAGMA table_xinfo` once and returns the table's column set after
    /// growth. Runs inside the caller's write transaction, so the `ALTER TABLE` commits or rolls back with the row.
    static func addMissingScalarColumns(
        for members: [String: JSONValue],
        to table: String,
        known: Set<String>,
        db: Database
    ) throws -> Set<String> {
        let candidates = inferredColumns(from: members, limit: Int.max).filter { !known.contains($0.name) }
        guard !candidates.isEmpty else { return known }
        let physical = try physicalName(of: table)
        var columns = try existingColumnNames(of: physical, db: db)
        var generated = try generatedColumns(of: physical, db: db).count
        let startedBelowCap = generated < maxGeneratedColumns
        var skipped: [String] = []
        let now = StoreTimestamp.string(from: Date())
        for column in candidates where !columns.contains(column.name) {
            // Past the cap the key stays in `data`, readable with json_extract; no error.
            guard generated < maxGeneratedColumns else {
                skipped.append(column.name)
                continue
            }
            generated += 1
            try addGeneratedColumn(SQLIdentifier(column.name), type: column.type, to: physical, db: db)
            try recordColumn(column.name, type: column.type, table: table, now: now, db: db)
            columns.insert(column.name)
        }
        // Only the call that crosses the cap starts below it, so this logs once per table. A count, never a name.
        if !skipped.isEmpty, startedBelowCap {
            let (cap, count) = (maxGeneratedColumns, skipped.count)
            columnCapLogger.notice("A user table hit \(cap) generated columns; \(count) keys stay in data")
        }
        // The keys left in `data` count as handled, so a table at the cap does not re-read its schema per row.
        return columns.union(skipped)
    }

    static func existingColumnNames(of table: SQLIdentifier, db: Database) throws -> Set<String> {
        let rows = try Row.fetchAll(db, sql: "PRAGMA table_xinfo(\(table.quoted))")
        return Set(rows.compactMap { $0["name"] as String? })
    }

    /// The generated columns of `table` with their declared types, in `PRAGMA table_xinfo` order.
    ///
    /// The type is read from `meta_user_table_columns` first, which is what keeps `datetime` apart from `text`
    /// (both are `TEXT` in SQLite); a column with no row falls back to its SQLite affinity.
    static func declaredColumns(of table: SQLIdentifier, db: Database) throws -> [DeclaredColumn] {
        let stored = try Dictionary(
            Row.fetchAll(
                db,
                sql: "SELECT name, type FROM meta_user_table_columns WHERE \"table\" = ?",
                arguments: [String(table.rawValue.dropFirst(tableNamePrefix.count))]
            ).compactMap { row -> (String, ColumnType)? in
                guard let name = row["name"] as String?, let raw = row["type"] as String?,
                      let type = ColumnType(rawValue: raw) else { return nil }
                return (name, type)
            },
            uniquingKeysWith: { first, _ in first }
        )
        return try generatedColumns(of: table, db: db).map { column in
            DeclaredColumn(name: column.name, type: stored[column.name] ?? column.type)
        }
    }

    /// The generated columns of `table`, typed by SQLite affinity alone (`PRAGMA table_xinfo`).
    ///
    /// `hidden = 2` marks a `VIRTUAL` and `hidden = 3` a `STORED` generated column; ordinary columns are `0`
    /// and `hidden` columns of virtual tables are `1`.
    static func generatedColumns(of table: SQLIdentifier, db: Database) throws -> [DeclaredColumn] {
        let rows = try Row.fetchAll(db, sql: "PRAGMA table_xinfo(\(table.quoted))")
        return rows.compactMap { row in
            guard let hidden = row["hidden"] as Int?, hidden == 2 || hidden == 3,
                  let name = row["name"] as String? else { return nil }
            let declaredType = (row["type"] as String?) ?? ""
            return DeclaredColumn(name: name, type: ColumnType.fromSQLiteType(declaredType))
        }
    }

    /// Records a declared column's logical type in `meta_user_table_columns` (v004).
    static func recordColumn(_ name: String, type: ColumnType, table: String, now: String, db: Database) throws {
        guard type != .json else { return }
        try db.execute(
            sql: "INSERT INTO meta_user_table_columns (\"table\", name, type, created_at) VALUES (?, ?, ?, ?)",
            arguments: [table, name, type.rawValue, now]
        )
    }

    /// Moves a table's metadata rows from `old` to `new` (user-facing names); called by `renameTable`.
    static func renameMetadata(from old: String, to new: String, db: Database) throws {
        try db.execute(sql: "UPDATE meta_user_tables SET \"table\" = ? WHERE \"table\" = ?", arguments: [new, old])
        try db.execute(
            sql: "UPDATE meta_user_table_columns SET \"table\" = ? WHERE \"table\" = ?", arguments: [new, old]
        )
    }

    /// Bytes used by `table` and its indexes, via the `dbstat` virtual table; `nil` when it is unavailable.
    static func sizeBytes(of table: SQLIdentifier, db: Database) throws -> Int64? {
        let sql = """
        SELECT total(pgsize) FROM dbstat
        WHERE name = ? OR name IN (SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = ?)
        """
        guard let total = try? Double.fetchOne(db, sql: sql, arguments: [table.rawValue, table.rawValue]),
              total.isFinite else { return nil }
        return Int64(total)
    }
}
