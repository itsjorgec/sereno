// v015_dashboard_assistant_saves — which dashboards an assistant saved over MCP and nobody changed since
// (ADR 0044 §4).
//
// One additive column, so a v014 database migrates in place and every existing row is the user's (`NULL`). A save
// through MCP's `create_or_update_dashboard` writes `updated_at` and `mcp_saved_at` with the same text in one
// transaction (`DashboardRepository.saveFromAssistant`); every other save (`DashboardRepository.save`) clears the
// column. So "created by an assistant and unchanged in the app since" is `mcp_saved_at IS NOT NULL AND
// mcp_saved_at = updated_at`. The column is in no document, export, backup or diagnostics.

/// SQL statements of migration `v015_dashboard_assistant_saves` (ADR 0044 §4).
enum V015DashboardAssistantSaves {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = [
        "ALTER TABLE dashboards ADD COLUMN mcp_saved_at TEXT",
    ]
}
