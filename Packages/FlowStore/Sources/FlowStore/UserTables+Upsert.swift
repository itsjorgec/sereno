// UserTables upsert — the Store action's `upsert` mode and first-row column inference (PRD §7.2 A6, §9.3).
import FlowEngine
import GRDB

public extension UserTables {
    /// Inserts `row`, or replaces the `data` of the row whose `keyFields` hold the same values, and returns
    /// the row's `id` (PRD §7.2 A6 `mode: upsert` with `key_fields[]`).
    ///
    /// On first use for a given key the `UNIQUE` index `user_<table>_<field…>_key` is created over the
    /// generated columns named in `keyFields` (see ``ensureUniqueKey(_:on:db:)``).
    @discardableResult
    func upsert(_ row: JSONValue, into table: String, keyFields: [String]) async throws -> Int64 {
        try await database.writeUserTables { db in
            try UserTables.upsert(row, into: table, keyFields: keyFields, db: db)
        }
    }

    /// ``upsert(_:into:keyFields:)`` inside a caller-owned transaction.
    ///
    /// - Throws: ``UserTableError/keyFieldNotAColumn(table:field:)`` when a key field is not a generated
    ///   column; ``UserTableError/missingKeyValue(_:)`` when `row` lacks one;
    ///   ``UserTableError/duplicateKeyValues(table:fields:)`` when existing rows block the index.
    @discardableResult
    static func upsert(_ row: JSONValue, into table: String, keyFields: [String], db: Database) throws -> Int64 {
        let physical = try physicalName(of: table)
        guard let members = row.objectValue else { throw UserTableError.rowIsNotAnObject(row.typeName) }
        guard try db.tableExists(physical.rawValue) else { throw UserTableError.tableNotFound(table) }
        let keys = try keyFields.map { try SQLIdentifier($0) }
        let generated = try Set(declaredColumns(of: physical, db: db).map(\.name))
        for key in keys where !generated.contains(key.rawValue) {
            throw UserTableError.keyFieldNotAColumn(table: table, field: key.rawValue)
        }
        for key in keys where (members[key.rawValue] ?? .null).isNull {
            throw UserTableError.missingKeyValue(key.rawValue)
        }
        try ensureUniqueKey(keys, on: physical, db: db)
        let target = keys.map(\.quoted).joined(separator: ", ")
        // SQLite's upsert: the conflict target names the generated columns the UNIQUE index covers. The row is
        // a bound parameter; only validated identifiers are spliced in.
        let id = try Int64.fetchOne(
            db,
            sql: """
            INSERT INTO \(physical.quoted) (data) VALUES (?)
            ON CONFLICT (\(target)) DO UPDATE SET data = excluded.data, updated_at = \(timestampDefault)
            RETURNING id
            """,
            arguments: [row.description]
        )
        return id ?? db.lastInsertedRowID
    }

    /// Creates `UNIQUE INDEX user_<table>_<field…>_key` over `keys` unless it exists (PRD §7.2 A6).
    static func ensureUniqueKey(_ keys: [SQLIdentifier], on table: SQLIdentifier, db: Database) throws {
        let parts = [table.rawValue] + keys.map(\.rawValue) + ["key"]
        let index = try SQLIdentifier(composite: parts.joined(separator: SQLIdentifier.compositeSeparator))
        // A key index made before the `__` separator carries the old single-underscore name; it still counts.
        let legacy = parts.joined(separator: "_")
        guard try !db.indexes(on: table.rawValue).contains(where: { $0.name == index.rawValue || $0.name == legacy })
        else { return }
        let columns = keys.map(\.quoted).joined(separator: ", ")
        do {
            try db.execute(sql: "CREATE UNIQUE INDEX \(index.quoted) ON \(table.quoted)(\(columns))")
        } catch let error as DatabaseError where error.resultCode == .SQLITE_CONSTRAINT {
            throw UserTableError.duplicateKeyValues(
                table: String(table.rawValue.dropFirst(tableNamePrefix.count)),
                fields: keys.map(\.rawValue)
            )
        }
    }

    /// The generated columns a table created from `row` gets: one per top-level scalar key (PRD §9.3
    /// "generated virtual columns for top-level scalar keys present in the first row"), sorted by name.
    ///
    /// Strings map to ``ColumnType/text``, numbers to ``ColumnType/number``, booleans to
    /// ``ColumnType/boolean``. `null`, arrays and objects stay nested in `data` (there is no scalar type to
    /// declare), as do keys that are not valid identifiers or are reserved; all remain queryable through
    /// `json_extract` and can be promoted later (DESIGN §10).
    static func inferredColumns(
        from row: [String: JSONValue], limit: Int? = nil
    ) -> [DeclaredColumn] {
        row.keys.sorted().compactMap { key -> DeclaredColumn? in
            guard SQLIdentifier.isValid(key), !reservedColumnNames.contains(key) else { return nil }
            return switch row[key] {
            case .string: DeclaredColumn(name: key, type: .text)
            case .number: DeclaredColumn(name: key, type: .number)
            case .bool: DeclaredColumn(name: key, type: .boolean)
            case .null, .array, .object, nil: nil
            }
        }.prefix(limit ?? maxGeneratedColumns).map(\.self)
    }
}
