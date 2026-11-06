// v008_device_log_last_change — the index behind "Changed … ago" per capability (D-85, D-90).
//
// One additive statement, so a database written by a v007 build migrates in place (building the index over an
// existing log is one pass at launch):
//
// - `idx_device_state_log_device_kind_capability_observed_at` — `(device_id, kind, capability, observed_at)`.
//   ``DeviceLogRepository/lastChanges(deviceID:)`` walks it as a skip scan: one seek for each capability of the
//   device and one for its newest `state` row, so the cost grows with the number of capabilities, not with the
//   rows logged. Without it, the `(device_id, observed_at)` index of v001 visits every row of the device and sorts
//   them for the GROUP BY. A filter by device, kind and capability (the Data tab's "View history in Data") also
//   reads it newest-first without a sort.
import GRDB

/// SQL statements of migration `v008_device_log_last_change` (D-85, D-90).
enum V008DeviceLogLastChange {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = [
        """
        CREATE INDEX idx_device_state_log_device_kind_capability_observed_at \
        ON device_state_log(device_id, kind, capability, observed_at)
        """,
    ]
}
