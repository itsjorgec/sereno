// UserTables+QueryPlan — the query plan of a read-only statement, for tests that pin which index a Data query uses.
// It goes through the same guard as `query(sql:arguments:)`, so only an allowed SELECT is ever planned, and values
// stay bound parameters.

import GRDB

public extension UserTables {
    /// The `detail` lines of `EXPLAIN QUERY PLAN` for `sql` with `arguments` bound, in plan order.
    ///
    /// For tests only (`@_spi(Testing)`): it is not part of the ordinary FlowStore API. It applies the same guard as
    /// ``query(sql:arguments:limit:)`` before planning: the text starts with `SELECT`/`WITH`; exactly one statement
    /// compiles (a second statement is refused with ``QueryError/Kind-swift.enum/multipleStatements`` and nothing is
    /// planned); SQLite reports it read-only; every table it reads passes the query-mode allowlist. It runs inside
    /// `Database.readOnly`, values are bound parameters, and the statement itself is never executed (only its plan).
    @_spi(Testing)
    func queryPlan(sql: String, arguments: [QueryArgument] = []) async throws -> [String] {
        try await database.read { db in
            try db.readOnly {
                do {
                    return try plan(sql: sql, arguments: arguments, db: db)
                } catch let error as DatabaseError {
                    if error.resultCode == .SQLITE_MISUSE, error.message?.hasPrefix("Multiple statements") == true {
                        throw QueryError(kind: .multipleStatements, message: "Run one statement at a time.")
                    }
                    throw QueryError(kind: .sqlite, message: error.message ?? "The statement could not be planned.")
                }
            }
        }
    }
}

private extension UserTables {
    func plan(sql: String, arguments: [QueryArgument], db: Database) throws -> [String] {
        guard let keyword = UserTables.leadingKeyword(of: sql), keyword == "SELECT" || keyword == "WITH" else {
            throw QueryError(kind: .notReadOnly, message: "Only SELECT queries can be planned.")
        }
        let statement = try db.makeStatement(sql: sql)
        guard statement.isReadonly else {
            throw QueryError(kind: .notReadOnly, message: "Only read-only SELECT queries can be planned.")
        }
        _ = try UserTables.checkTables(read: statement.databaseRegion, db: db)
        return try Row.fetchAll(
            db, sql: "EXPLAIN QUERY PLAN " + sql,
            arguments: StatementArguments(arguments.map(\.databaseValue))
        ).map { $0["detail"] as String }
    }
}
