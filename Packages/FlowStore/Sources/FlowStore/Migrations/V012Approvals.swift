// v012_approvals — approval channels and the pending row of a waiting run (ADR 0040 §3, §4).
//
// Additive: two new engine tables, four indexes and one seeded row, so a v011 database migrates in place.
// `approval_channels` holds one row per channel; `config` is a JSON object of channel ids, user ids, a public
// key and credential *names*, never a secret (ADR 0019). The `mac` row is seeded with a fixed id, so every Mac
// (and every backup) names the built-in channel the same way. `pending_approvals` is runtime state: the SHA-256
// of the one-time token (32 bytes, never the token), the rendered question and, once answered, the decision. It
// goes with its run (`ON DELETE CASCADE`); `channel_id` has no foreign key, so restoring channels from a backup
// never deletes a waiting run's row. Both are engine tables (no `user_` prefix), so the query guard refuses them.
// The `flow_versions` retention exemption for waiting runs is code (`FlowRepository.snapshot`), not schema.
import GRDB

/// SQL and seed of migration `v012_approvals` (ADR 0040 §3, §4).
enum V012Approvals {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator`` before ``seed(_:now:)``.
    static let statements: [String] = [
        """
        CREATE TABLE approval_channels (
            id TEXT PRIMARY KEY NOT NULL,
            slug TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL CHECK (kind IN ('mac', 'slack', 'discord', 'teams')),
            name TEXT NOT NULL,
            enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
            config TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(config) AND json_type(config) = 'object'),
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        )
        """,
        """
        CREATE TABLE pending_approvals (
            id TEXT PRIMARY KEY NOT NULL,
            run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
            execution_id TEXT NOT NULL,
            flow_id TEXT NOT NULL,
            flow_version INTEGER NOT NULL,
            channel_id TEXT NOT NULL,
            token_hash BLOB NOT NULL UNIQUE CHECK (typeof(token_hash) = 'blob' AND length(token_hash) = 32),
            requested_at TEXT NOT NULL,
            expires_at TEXT NOT NULL,
            on_timeout TEXT NOT NULL CHECK (on_timeout IN ('denied', 'approved')),
            responders TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(responders) AND json_type(responders) = 'array'),
            rendered_title TEXT,
            rendered_body TEXT,
            labels TEXT NOT NULL CHECK (json_valid(labels)),
            message_ref TEXT CHECK (message_ref IS NULL OR json_valid(message_ref)),
            state TEXT NOT NULL DEFAULT 'pending'
                CHECK (state IN ('pending', 'answered', 'timed_out', 'cancelled')),
            decision TEXT CHECK (decision IS NULL OR decision IN ('approved', 'denied', 'timed_out')),
            decided_by TEXT CHECK (decided_by IS NULL OR json_valid(decided_by)),
            decided_at TEXT,
            comment TEXT,
            refused_responders INTEGER NOT NULL DEFAULT 0
        )
        """,
        "CREATE INDEX idx_pending_approvals_run_id ON pending_approvals(run_id)",
        "CREATE INDEX idx_pending_approvals_flow_id_state ON pending_approvals(flow_id, state)",
        "CREATE INDEX idx_pending_approvals_state_expires_at ON pending_approvals(state, expires_at)",
        "CREATE INDEX idx_pending_approvals_requested_at ON pending_approvals(requested_at)",
    ]

    /// Inserts the built-in `mac` channel ("This Mac", enabled, no config), stamped `now`.
    static func seed(_ db: Database, now: String) throws {
        try db.execute(
            sql: """
            INSERT INTO approval_channels (id, slug, kind, name, enabled, config, created_at, updated_at)
            VALUES (?, 'mac', 'mac', ?, 1, '{}', ?, ?)
            """,
            arguments: [ApprovalChannelRecord.macChannelID.uuidString, ApprovalChannelRecord.macChannelName, now, now]
        )
    }
}
