// MCPTools+Query — `query_table` (ADR 0039 §4 tool 8): the Data tab's read-only query mode, unchanged. Its guard is
// the whole policy: one SELECT / WITH, read-only, `user_*` tables and the built-in views only.

import FlowEngine
import FlowStore
import Foundation

extension MCPTools {
    static func queryTable(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "query_table",
            title: "Query a table",
            description: """
            Runs one read-only SQLite SELECT or WITH statement over the user's tables (user_*) and the built-in \
            views builtin_device_events, builtin_flow_runs and builtin_flows, as the Data tab's query mode does. \
            Engine tables, sqlite_* and pragma_* are refused. Returns columns, rows, is_truncated and duration_ms.
            """,
            inputSchema: MCPTool.schema([
                "sql": MCPTool.property("string", "One SELECT or WITH statement."),
                "limit": MCPTool.property(
                    "integer", "Rows to return, 1 to 1000 (default 1000).", ["minimum": 1, "maximum": 1000]
                ),
            ], required: ["sql"]),
            handler: { arguments throws(MCPToolFailure) in
                guard let sql = try arguments.string("sql") else { throw MCPToolFailure("sql is required.") }
                let limit = try arguments.integer(
                    "limit", in: 1 ... UserTables.defaultQueryLimit, default: UserTables.defaultQueryLimit
                )
                guard let tables = try await source.require().userTables else { throw MCPRuntimeSource.notRunning }
                let result: QueryResult
                do {
                    result = try await tables.query(sql: sql, limit: limit)
                } catch let error as QueryError {
                    throw MCPToolFailure(error.description)
                } catch {
                    throw MCPToolFailure("The query failed: \(error)")
                }
                let columns: [JSONValue] = result.columns.map { column in
                    ["name": .string(column.name), "type": .string(column.type.rawValue)]
                }
                let milliseconds = result.duration.components.seconds * 1000
                    + result.duration.components.attoseconds / 1_000_000_000_000_000
                return [
                    "columns": .array(columns),
                    "rows": .array(result.rows.map(JSONValue.array)),
                    "is_truncated": .bool(result.isTruncated),
                    "duration_ms": .number(Double(milliseconds)),
                ]
            }
        )
    }
}
