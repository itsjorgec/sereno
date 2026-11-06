// StoreExecutor — the Store action: write one row to a user table (PRD §7.2 A6, §9.3; ADR 0023 §2, §5).
import FlowEngine
import GRDB
import Synchronization

/// Executes `store` actions (PRD §7.2 A6). Lives in FlowStore because it needs the database (ADR 0023 §5).
///
/// Config: `table` (a slug; the table is created on first write), `row` (JSON whose strings may be
/// templates, or a single template yielding an object), `mode` (`insert`, the default, or `upsert`) and,
/// for `upsert`, `key_fields` (a non-empty list of column names).
///
/// Emits `{ "table", "row_id", "inserted_at" }`; for an upsert that updated an existing row, `row_id` is that
/// row and `inserted_at` the time of this write.
///
/// With `each` (ADR 0033 §4) the row is rendered once per element with `item` bound, every row is written in one
/// transaction, and the output adds `row_ids` (element order) and `count`; `row_id` and `inserted_at` are the last
/// row's, `null` for an empty array, which writes nothing (not even the table). A failing row fails the action with
/// its element index (`each[2]: …`) and writes no row.
///
/// A rendered row containing a `$credential:` placeholder anywhere is refused with `credential_in_row`:
/// placeholders are only resolved by sending executors, and even the placeholder text does not belong in a
/// user table (ADR 0023 §2, PRD §5.5).
public struct StoreExecutor: ActionExecutor {
    /// The database holding the user tables.
    public let database: AppDatabase

    /// Column names per user table, so a row whose scalar keys are all known costs a Set lookup (see ``write``).
    let columnCache = ColumnCache()

    /// Codes this executor throws, besides the runner's `invalid_config` (ADR 0023 §3).
    public enum Code {
        /// The rendered row contains a credential placeholder.
        public static let credentialInRow = "credential_in_row"
        /// The rendered `row` is not a JSON object.
        public static let rowNotObject = "row_not_object"
        /// An upsert row has no value for a key field.
        public static let missingKeyField = "missing_key_field"
        /// Existing rows share key values, so the upsert key's `UNIQUE` index cannot be created.
        public static let duplicateKey = "duplicate_key"
        /// `each` rendered to something other than an array (ADR 0033 §4).
        public static let eachNotArray = "each_not_array"
        /// `each` gave more than `StoreConfig.eachLimit` elements; nothing is written (ADR 0033 §4).
        public static let eachTooLong = "each_too_long"
    }

    public init(database: AppDatabase) {
        self.database = database
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let issues = StoreConfig.issues(in: input.action.config)
        guard issues.isEmpty, let request = StoreConfig(config: input.action.config) else {
            let detail = issues.map { "\($0.field): \($0.message)" }.joined(separator: " ")
            throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: detail)
        }
        guard let each = request.each else {
            let row = try Self.renderRow(request.row, context: input.context)
            try Task.checkCancellation()
            let written = try await write(request, rows: [row])
            return ExecutionResult(output: [
                "table": .string(request.table),
                "row_id": .number(Double(written.rowIDs[0])),
                "inserted_at": .string(written.timestamp),
            ])
        }
        let rows = try Self.renderRows(request.row, each: each, context: input.context)
        try Task.checkCancellation()
        var rowIDs: [Int64] = []
        var insertedAt = JSONValue.null
        if !rows.isEmpty {
            let written = try await write(request, rows: rows)
            rowIDs = written.rowIDs
            insertedAt = .string(written.timestamp)
        }
        return ExecutionResult(output: [
            "table": .string(request.table),
            "row_id": rowIDs.last.map { .number(Double($0)) } ?? .null,
            "inserted_at": insertedAt,
            "row_ids": .array(rowIDs.map { .number(Double($0)) }),
            "count": .number(Double(rowIDs.count)),
        ])
    }

    /// Renders `row` against `context` and checks it is an object free of credential placeholders.
    private static func renderRow(_ row: JSONValue, context: [String: JSONValue]) throws -> [String: JSONValue] {
        let rendered = try Template.renderValue(row, context: context)
        guard let members = rendered.objectValue else {
            throw ActionError(
                code: Code.rowNotObject,
                message: "row must render to a JSON object; it rendered to \(rendered.typeName)."
            )
        }
        if let path = CredentialScan.firstPlaceholder(in: rendered, at: "row") {
            throw ActionError(
                code: Code.credentialInRow,
                message: "\(path) holds a credential; credentials cannot be stored in a table."
            )
        }
        return members
    }

    /// Renders `each`, then `row` once per element with `item` bound to it over a copy of the Flow context, so
    /// `item` never reaches the context of later actions (ADR 0033 §4). Every row is rendered before any write.
    private static func renderRows(
        _ row: JSONValue,
        each: TemplateField,
        context: [String: JSONValue]
    ) throws -> [[String: JSONValue]] {
        let rendered = try Template.render(each.raw, context: context)
        guard let elements = rendered.arrayValue else {
            throw ActionError(
                code: Code.eachNotArray,
                message: "each must render to an array; it rendered to \(rendered.typeName)."
            )
        }
        guard elements.count <= StoreConfig.eachLimit else {
            throw ActionError(
                code: Code.eachTooLong,
                message: "each gave \(elements.count) elements; one Store writes at most \(StoreConfig.eachLimit) rows."
            )
        }
        var scope = context
        var rows: [[String: JSONValue]] = []
        rows.reserveCapacity(elements.count)
        for (index, element) in elements.enumerated() {
            scope[StoreConfig.eachElementRoot] = element
            do {
                try rows.append(renderRow(row, context: scope))
            } catch let error as ActionError {
                throw ActionError(code: error.code, message: Self.prefix(index) + error.message)
            } catch let error as TemplateError {
                throw TemplateError(code: error.code, message: Self.prefix(index) + error.message, range: error.range)
            }
        }
        return rows
    }

    /// The element a failure belongs to, by index only: messages never echo row contents (ADR 0022 §7).
    static func prefix(_ index: Int) -> String {
        "each[\(index)]: "
    }

    /// A table-API failure on the row of element `index`, carried out of the transaction so it rolls back.
    private struct RowFailure: Error {
        let index: Int?
        let error: UserTableError
    }

    /// Creates the table on first write (from the first row's scalar keys), adds columns for new scalar keys,
    /// writes every row and reads back the last one's `updated_at`, in one transaction: all rows or none.
    private func write(
        _ request: StoreConfig,
        rows: [[String: JSONValue]]
    ) async throws -> (rowIDs: [Int64], timestamp: String) {
        // Element indexes go into messages only when `each` is set, so a single row's errors read as before.
        let indexed = request.each != nil
        do {
            let physical = try UserTables.physicalName(of: request.table)
            let written = try await database.writeUserTables { db in
                if try !db.tableExists(physical.rawValue) {
                    try UserTables.createTable(
                        request.table,
                        columns: UserTables.inferredColumns(from: rows[0]),
                        db: db
                    )
                }
                // Grow the table by any scalar key a row brings that has no column yet (a key null in the first
                // row, or new in a later one), in this transaction. The cache is keyed by the schema cookie, so a
                // drop, recreate, rename or promote anywhere invalidates it without a hook in those paths.
                let schemaVersion = try Self.schemaVersion(db)
                let known = columnCache.columns(of: physical.rawValue, schemaVersion: schemaVersion)
                var columns = known
                var rowIDs: [Int64] = []
                rowIDs.reserveCapacity(rows.count)
                for (index, members) in rows.enumerated() {
                    do {
                        columns = try UserTables.addMissingScalarColumns(
                            for: members, to: request.table, known: columns, db: db
                        )
                        let row = JSONValue.object(members)
                        let rowID = switch request.mode {
                        case .insert: try UserTables.insert(row, into: request.table, db: db)
                        case .upsert:
                            try UserTables.upsert(row, into: request.table, keyFields: request.keyFields, db: db)
                        }
                        rowIDs.append(rowID)
                    } catch let error as UserTableError {
                        throw RowFailure(index: indexed ? index : nil, error: error)
                    }
                }
                let stamp = try String.fetchOne(
                    db,
                    sql: "SELECT updated_at FROM \(physical.quoted) WHERE id = ?",
                    arguments: [rowIDs.last]
                )
                // Growth and a first upsert's unique index both bump the cookie; tag the cache with the final one.
                let changedSchema = columns != known || request.mode == .upsert
                let finalVersion = changedSchema ? try Self.schemaVersion(db) : schemaVersion
                return (rowIDs: rowIDs, stamp: stamp ?? "", columns: columns, schemaVersion: finalVersion)
            }
            // Only after commit: a rolled-back ALTER must never reach the cache.
            columnCache.store(written.columns, for: physical.rawValue, schemaVersion: written.schemaVersion)
            return (written.rowIDs, written.stamp)
        } catch let failure as RowFailure {
            let error = Self.actionError(for: failure.error)
            guard let index = failure.index else { throw error }
            throw ActionError(code: error.code, message: Self.prefix(index) + error.message)
        } catch let error as UserTableError {
            throw Self.actionError(for: error)
        }
    }

    /// Maps a table-API failure onto the action error the run records (ADR 0023 §3).
    static func schemaVersion(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "PRAGMA schema_version") ?? 0
    }

    static func actionError(for error: UserTableError) -> ActionError {
        switch error {
        case let .keyFieldNotAColumn(table, field):
            ActionError(
                code: ActionError.RunnerCode.invalidConfig,
                message: "key_fields: “\(field)” is not a column of table “\(table)”. "
                    + "Key fields must be top-level scalar fields of the table's first row, or promoted columns."
            )
        case let .missingKeyValue(field):
            ActionError(code: Code.missingKeyField, message: "The row has no value for key field “\(field)”.")
        case .duplicateKeyValues:
            ActionError(code: Code.duplicateKey, message: error.description)
        default:
            ActionError(code: ActionError.RunnerCode.invalidConfig, message: error.description)
        }
    }
}

// MARK: - Credential scan

/// Finds `$credential:` placeholders in a rendered value (ADR 0023 §2).
/// The executor's per-table column sets, valid for one SQLite schema cookie (`PRAGMA schema_version`). Every DDL
/// statement bumps the cookie, so an entry from before any drop, recreate, rename or promote is never served.
final class ColumnCache: Sendable {
    private struct State {
        var schemaVersion = -1
        var tables: [String: Set<String>] = [:]
    }

    private let state = Mutex(State())

    /// The cached columns of `table`, or an empty set when nothing is cached for this schema version.
    func columns(of table: String, schemaVersion: Int) -> Set<String> {
        state.withLock { state in
            state.schemaVersion == schemaVersion ? state.tables[table] ?? [] : []
        }
    }

    func store(_ columns: Set<String>, for table: String, schemaVersion: Int) {
        state.withLock { state in
            if state.schemaVersion != schemaVersion {
                state = State(schemaVersion: schemaVersion)
            }
            state.tables[table] = columns
        }
    }
}

enum CredentialScan {
    /// The field path of the first string (or object key) containing a placeholder, or `nil`. Matches the
    /// prefix anywhere in a string, because a template like `"k={{ credentials.x }}"` embeds it.
    static func firstPlaceholder(in value: JSONValue, at path: String) -> String? {
        switch value {
        case let .string(text):
            return text.contains(CredentialPlaceholder.prefix) ? path : nil
        case let .array(elements):
            for (index, element) in elements.enumerated() {
                if let found = firstPlaceholder(in: element, at: "\(path)[\(index)]") {
                    return found
                }
            }
            return nil
        case let .object(members):
            for key in members.keys.sorted() {
                if key.contains(CredentialPlaceholder.prefix) {
                    return path
                }
                if let found = firstPlaceholder(in: members[key] ?? .null, at: "\(path).\(key)") {
                    return found
                }
            }
            return nil
        case .null, .bool, .number:
            return nil
        }
    }
}
