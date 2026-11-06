// UserTables+QueryPlan — the query plan of a read-only statement, for tests that pin which index a Data query uses.
// It goes through the same guard as `query(sql:arguments:)`, so only an allowed SELECT is ever planned, and values
// stay bound parameters.

import GRDB

public extension UserTables {
    /// The `detail` lines of `EXPLAIN QUERY PLAN` for `sql` with `arguments` bound, in plan order. Plans only a
    /// single read-only `SELECT`/`WITH` over the tables ``query(sql:arguments:limit:)`` admits; nothing is run.
    func queryPlan(sql: String, arguments: [QueryArgument] = []) async throws -> [String] {
        try await database.read { db in
            try db.readOnly {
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
    }
}
