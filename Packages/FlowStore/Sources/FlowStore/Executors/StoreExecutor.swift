// StoreExecutor — the Store action: write one row to a user table (PRD §7.2 A6, §9.3; ADR 0023 §2, §5).
import FlowEngine
import GRDB

/// Executes `store` actions (PRD §7.2 A6). Lives in FlowStore because it needs the database (ADR 0023 §5).
///
/// Config: `table` (a slug; the table is created on first write), `row` (JSON whose strings may be
/// templates, or a single template yielding an object), `mode` (`insert`, the default, or `upsert`) and,
/// for `upsert`, `key_fields` (a non-empty list of column names).
///
/// Emits `{ "table", "row_id", "inserted_at" }`; for an upsert that updated an existing row, `row_id` is that
/// row and `inserted_at` the time of this write.
///
/// A rendered row containing a `$credential:` placeholder anywhere is refused with `credential_in_row`:
/// placeholders are only resolved by sending executors, and even the placeholder text does not belong in a
/// user table (ADR 0023 §2, PRD §5.5).
public struct StoreExecutor: ActionExecutor {
    /// The database holding the user tables.
    public let database: AppDatabase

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
    }

    public init(database: AppDatabase) {
        self.database = database
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let request = try StoreRequest(config: input.action.config)
        let rendered = try Template.renderValue(request.row, context: input.context)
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
        try Task.checkCancellation()
        let written = try await write(request, row: rendered, members: members)
        return ExecutionResult(output: [
            "table": .string(request.table),
            "row_id": .number(Double(written.rowID)),
            "inserted_at": .string(written.timestamp),
        ])
    }

    /// Creates the table on first write, writes the row and reads back its `updated_at`, in one transaction.
    private func write(
        _ request: StoreRequest,
        row: JSONValue,
        members: [String: JSONValue]
    ) async throws -> (rowID: Int64, timestamp: String) {
        do {
            return try await database.write { db in
                let physical = try UserTables.physicalName(of: request.table)
                if try !db.tableExists(physical.rawValue) {
                    try UserTables.createTable(
                        request.table,
                        columns: UserTables.inferredColumns(from: members),
                        db: db
                    )
                }
                let rowID = switch request.mode {
                case .insert: try UserTables.insert(row, into: request.table, db: db)
                case .upsert: try UserTables.upsert(row, into: request.table, keyFields: request.keyFields, db: db)
                }
                let stamp = try String.fetchOne(
                    db,
                    sql: "SELECT updated_at FROM \(physical.quoted) WHERE id = ?",
                    arguments: [rowID]
                )
                return (rowID, stamp ?? "")
            }
        } catch let error as UserTableError {
            throw Self.actionError(for: error)
        }
    }

    /// Maps a table-API failure onto the action error the run records (ADR 0023 §3).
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

// MARK: - Config

/// The Store action's config, validated (PRD §7.2 A6).
///
/// Task 3.1's typed `StoreConfig` replaces this at merge; until then the executor validates the raw keys
/// itself, reporting each problem as `invalid_config` naming the field.
struct StoreRequest: Sendable, Hashable {
    enum Mode: String, Sendable {
        case insert
        case upsert
    }

    var table: String
    var row: JSONValue
    var mode: Mode
    var keyFields: [String]

    init(config: [String: JSONValue]) throws(ActionError) {
        guard let table = config["table"]?.stringValue, SQLIdentifier.isValid(table) else {
            throw Self
                .invalid("table must be a name of lower-case letters, digits and underscores, starting with a letter.")
        }
        guard let row = config["row"], !row.isNull else {
            throw Self.invalid("row is required.")
        }
        let modeText = config["mode"]?.stringValue ?? Mode.insert.rawValue
        guard let mode = Mode(rawValue: modeText) else {
            throw Self.invalid("mode must be \"insert\" or \"upsert\".")
        }
        self.table = table
        self.row = row
        self.mode = mode
        keyFields = mode == .upsert ? try Self.keyFields(config["key_fields"]) : []
    }

    private static func keyFields(_ value: JSONValue?) throws(ActionError) -> [String] {
        guard let elements = value?.arrayValue, !elements.isEmpty else {
            throw invalid("key_fields must list at least one field when mode is \"upsert\".")
        }
        var fields: [String] = []
        for (index, element) in elements.enumerated() {
            guard let field = element.stringValue, SQLIdentifier.isValid(field),
                  !UserTables.reservedColumnNames.contains(field)
            else {
                throw invalid("key_fields[\(index)] must be the name of a column of the table.")
            }
            if !fields.contains(field) {
                fields.append(field)
            }
        }
        return fields
    }

    private static func invalid(_ message: String) -> ActionError {
        ActionError(code: ActionError.RunnerCode.invalidConfig, message: message)
    }
}

// MARK: - Credential scan

/// Finds `$credential:` placeholders in a rendered value (ADR 0023 §2).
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
