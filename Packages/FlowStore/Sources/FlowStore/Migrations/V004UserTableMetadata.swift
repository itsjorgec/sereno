// v004_user_table_metadata — what the Data tab needs that the generated columns cannot say themselves:
// when a user table was created and which logical type (`datetime` vs `text`) each column was declared with
// (PLAN slice 6 open items; PRD §9.3).
//
// Two new tables only; no existing table changes. The backfill reads `sqlite_master` and `PRAGMA table_xinfo`
// and writes the new tables, so a database that already holds user tables migrates in place.
import GRDB

/// SQL and backfill of migration `v004_user_table_metadata` (PRD §9.2, §9.3).
enum V004UserTableMetadata {
    /// DDL applied, in order, before ``backfill(_:now:)``. `"table"` is the user-facing name (no `user_`
    /// prefix); `type` is ``ColumnType/rawValue``.
    static let statements: [String] = [
        """
        CREATE TABLE user_table_meta (
            "table" TEXT PRIMARY KEY,
            created_at TEXT NOT NULL
        )
        """,
        """
        CREATE TABLE user_table_columns (
            "table" TEXT NOT NULL,
            name TEXT NOT NULL,
            type TEXT NOT NULL,
            created_at TEXT NOT NULL,
            PRIMARY KEY ("table", name)
        )
        """,
    ]

    /// Gives every existing `user_*` table a meta row stamped `now` and a column row per generated column.
    /// The type comes from the SQLite affinity, so a column that was a `datetime` reads back as `text`:
    /// the information was never stored before this migration.
    static func backfill(_ db: Database, now: String) throws {
        let physicalNames = try String.fetchAll(db, sql: """
        SELECT name FROM sqlite_master
        WHERE type = 'table' AND name LIKE 'user\\_%' ESCAPE '\\'
        AND name NOT IN ('user_table_meta', 'user_table_columns')
        ORDER BY name
        """)
        for physicalName in physicalNames {
            let name = String(physicalName.dropFirst(UserTables.tableNamePrefix.count))
            try db.execute(
                sql: "INSERT INTO user_table_meta (\"table\", created_at) VALUES (?, ?)",
                arguments: [name, now]
            )
            for column in try UserTables.generatedColumns(of: SQLIdentifier(physicalName), db: db) {
                try db.execute(
                    sql: "INSERT INTO user_table_columns (\"table\", name, type, created_at) VALUES (?, ?, ?, ?)",
                    arguments: [name, column.name, column.type.rawValue, now]
                )
            }
        }
    }
}
