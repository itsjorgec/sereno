// DeviceLogRepository+LastChange — when each capability of a device last changed, for "Changed … ago" on the
// device page (D-85) and "Now value · changed when" in the Flow inspector (D-90).
import Foundation
import GRDB

public extension DeviceLogRepository {
    /// Capability slug → the `observed_at` of the newest `state` row of `deviceID` for it. A capability with no
    /// `state` row is absent (the UI reads that as "No change recorded").
    ///
    /// "Changed" is any `state` row. The recorder writes one per `stateChanged` event, and DeviceKit publishes
    /// that only when the value differs from the last one published for the device and capability (the first
    /// reading after a launch or a home reload is a baseline, not a change), except for event-like capabilities
    /// such as `button`, where every press is an event. Reachability, added and removed rows are not changes of
    /// a capability and never count. Rows of capabilities that are now excluded are still returned; whether to
    /// show them is the caller's decision (FlowServices drops them).
    ///
    /// One statement: a skip scan over the v008 index, one seek per capability (``lastChangesSQL``).
    func lastChanges(deviceID: String) async throws -> [String: Date] {
        try await database.read { db in
            try Self.lastChanges(deviceID: deviceID, db: db)
        }
    }

    /// ``lastChanges(deviceID:)`` for several devices in one read transaction, keyed by device id; every
    /// requested id has an entry (empty when the device has no `state` row).
    func lastChanges(deviceIDs: [String]) async throws -> [String: [String: Date]] {
        let unique = Array(Set(deviceIDs))
        guard !unique.isEmpty else { return [:] }
        return try await database.read { db in
            var result: [String: [String: Date]] = [:]
            for id in unique {
                result[id] = try Self.lastChanges(deviceID: id, db: db)
            }
            return result
        }
    }
}

extension DeviceLogRepository {
    /// The newest `state` row's time per capability of the device bound to `?1`. The recursive part finds the
    /// device's capabilities in order (each step one seek past the previous slug); the outer part takes each
    /// one's `MAX(observed_at)` (one seek). Both read `idx_device_state_log_device_kind_capability_observed_at`
    /// only (a covering index), so the cost is the capability count times log(rows), never a scan of the log.
    static let lastChangesSQL = """
    WITH RECURSIVE caps(capability) AS (
        SELECT MIN(capability) FROM device_state_log WHERE device_id = ?1 AND kind = 'state'
        UNION ALL
        SELECT (
            SELECT MIN(l.capability) FROM device_state_log l
            WHERE l.device_id = ?1 AND l.kind = 'state' AND l.capability > caps.capability
        ) FROM caps WHERE caps.capability IS NOT NULL
    )
    SELECT capability, (
        SELECT MAX(m.observed_at) FROM device_state_log m
        WHERE m.device_id = ?1 AND m.kind = 'state' AND m.capability = caps.capability
    ) AS changed_at
    FROM caps WHERE capability IS NOT NULL
    """

    static func lastChanges(deviceID: String, db: Database) throws -> [String: Date] {
        let statement = try db.cachedStatement(sql: lastChangesSQL)
        var result: [String: Date] = [:]
        for row in try Row.fetchAll(statement, arguments: [deviceID]) {
            let capability: String = row["capability"]
            let stamp: String = row["changed_at"]
            result[capability] = try StoredValue.date(stamp, "device_state_log", "observed_at")
        }
        return result
    }
}
