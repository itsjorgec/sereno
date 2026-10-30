// v005_device_log — the columns, index and view the device event log needs (ADR 0030; PRD §9.1).
//
// Every statement is additive, so a database written by a v004 build migrates in place:
//
// - `device_state_log.previous` — the value before this change, JSON or NULL (unknown, or not a state row).
// - `device_state_log.kind` — `state | reachability | added | removed`; existing rows default to `state`.
// - `devices_cache.removed_at` — when the device left the home. A removed device keeps its cache row (so its
//   history keeps a name and room) and is marked rather than deleted; re-adding it clears the mark.
// - `idx_device_state_log_observed_at` — "newest first across all devices" and age-based pruning. The index
//   carries the rowid (`id`) implicitly, so `ORDER BY observed_at DESC, id DESC` walks it without a sort.
// - `builtin_device_events` — the read-only view the Data tab's "Built-in" group shows (D-57): the log joined
//   to the cache for `device_name` and `room`, NULL for a device the cache never saw.
import GRDB

/// SQL statements of migration `v005_device_log` (ADR 0030, PRD §9.2).
enum V005DeviceLog {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = [
        "ALTER TABLE device_state_log ADD COLUMN previous TEXT CHECK (previous IS NULL OR json_valid(previous))",
        """
        ALTER TABLE device_state_log ADD COLUMN kind TEXT NOT NULL DEFAULT 'state' \
        CHECK (kind IN ('state', 'reachability', 'added', 'removed'))
        """,
        "ALTER TABLE devices_cache ADD COLUMN removed_at TEXT",
        "CREATE INDEX idx_device_state_log_observed_at ON device_state_log(observed_at)",
        """
        CREATE VIEW builtin_device_events AS
        SELECT l.id, l.observed_at, l.device_id, c.name AS device_name, c.room, l.capability, l.value,
            l.previous, l.kind
        FROM device_state_log l LEFT JOIN devices_cache c ON c.id = l.device_id
        """,
    ]
}
