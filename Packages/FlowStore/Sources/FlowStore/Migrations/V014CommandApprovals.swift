// v014_command_approvals — the owner's approval of each Run Command script (ADR 0042 §7, §8).
//
// One additive statement, so a v013 database migrates in place. One row per command slug: approving a new version
// replaces the row. `sha256` is the approved file's hash, `approved_at` the ISO-8601 UTC text in whole seconds
// exactly as it went into the MAC (`CommandApprovalRecord.timestampText`), `content` the approved file (at most
// 256 KiB, kept for "Review changes…"), `mac` the HMAC-SHA256 over `CommandApprovalRecord.macMessage` with the
// Keychain key FlowServices holds; FlowStore never sees the key and never verifies. An engine table (no `user_`
// prefix), so the query guard refuses it; it is per Mac: never in an export, a backup or diagnostics (ADR 0042 §7).
import GRDB

/// SQL statements of migration `v014_command_approvals` (ADR 0042 §8).
enum V014CommandApprovals {
    /// The largest approved file, in bytes (ADR 0042 §4: a command file is at most 256 KiB). The table's CHECK
    /// repeats the number, frozen with the migration.
    static let maxContentBytes = 262_144

    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = [
        """
        CREATE TABLE command_approvals (
            slug TEXT PRIMARY KEY NOT NULL,
            sha256 TEXT NOT NULL,
            approved_at TEXT NOT NULL,
            content BLOB NOT NULL CHECK (typeof(content) = 'blob' AND length(content) <= 262144),
            mac TEXT NOT NULL
        )
        """,
    ]
}
