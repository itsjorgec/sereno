// DeviceLogRepository — the device event log and the device cache over SQLite (PRD §9.1; ADR 0030).
import FlowEngine
import Foundation
import GRDB

/// Reads and writes `device_state_log` and `devices_cache` (ADR 0030). The recorder in FlowServices appends
/// batches and keeps the cache; the Data tab and diagnostics read. Capability exclusion is the recorder's job:
/// the repository stores whatever it is given.
public struct DeviceLogRepository: Sendable {
    /// The database the log lives in.
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }
}

/// A filter over the log, newest first (`observed_at DESC, id DESC`).
public struct DeviceLogQuery: Sendable, Hashable {
    public var deviceID: String?
    public var capability: String?
    /// Only rows observed at or after this instant.
    public var since: Date?
    /// Only rows observed strictly before this instant.
    public var until: Date?
    /// Only rows of these kinds; `nil` or empty for every kind.
    public var kinds: Set<DeviceLogEntry.Kind>?
    /// Only rows strictly after this position in the ordering; pass the last row of the previous page.
    public var cursor: DeviceLogCursor?
    public var limit: Int

    public init(
        deviceID: String? = nil,
        capability: String? = nil,
        since: Date? = nil,
        until: Date? = nil,
        kinds: Set<DeviceLogEntry.Kind>? = nil,
        cursor: DeviceLogCursor? = nil,
        limit: Int = 500
    ) {
        self.deviceID = deviceID
        self.capability = capability
        self.since = since
        self.until = until
        self.kinds = kinds
        self.cursor = cursor
        self.limit = limit
    }
}

/// What one device-log retention pass deleted.
public struct DeviceLogPruneResult: Sendable, Hashable {
    public var rowsDeleted: Int
    /// Bytes left afterwards, as measured by ``DeviceLogRepository/stats()``.
    public var remainingBytes: Int

    public init(rowsDeleted: Int, remainingBytes: Int) {
        self.rowsDeleted = rowsDeleted
        self.remainingBytes = remainingBytes
    }
}

/// Size and span of the log, for diagnostics (numbers only, ADR 0029) and the Data tab overview.
public struct DeviceLogStats: Sendable, Hashable {
    public var rows: Int
    /// The size measure of ``DeviceLogRepository/prune(olderThan:maxBytes:)``.
    public var bytes: Int
    public var oldest: Date?
    public var newest: Date?

    public init(rows: Int, bytes: Int, oldest: Date?, newest: Date?) {
        self.rows = rows
        self.bytes = bytes
        self.oldest = oldest
        self.newest = newest
    }
}

// MARK: - Log

public extension DeviceLogRepository {
    /// Appends `entries` in one transaction; their `id` is ignored and assigned by SQLite.
    func append(_ entries: [DeviceLogEntry]) async throws {
        guard entries.isEmpty == false else { return }
        try await database.write { db in
            let statement = try db.makeStatement(sql: """
            INSERT INTO device_state_log (device_id, capability, value, previous, kind, observed_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """)
            for entry in entries {
                try statement.execute(arguments: [
                    entry.deviceID, entry.capability, entry.value, entry.previous, entry.kind.rawValue,
                    StoreTimestamp.string(from: entry.observedAt),
                ])
            }
        }
    }

    /// Every capability slug the log has recorded a state change for, sorted; Settings offers the non-standard ones
    /// for exclusion. Only `state` rows count: reachability and added/removed rows carry the log's own kind markers
    /// (`reachable`, `device`) in the capability column, and those are not capabilities (D-71).
    func distinctCapabilities() async throws -> [String] {
        try await database.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT DISTINCT capability FROM device_state_log WHERE kind = ? ORDER BY capability",
                arguments: [DeviceLogEntry.Kind.state.rawValue]
            )
        }
    }

    /// Rows matching `query`, newest first (`observed_at DESC, id DESC`), at most `query.limit`.
    func entries(matching query: DeviceLogQuery = DeviceLogQuery()) async throws -> [DeviceLogEntry] {
        try await database.read { db in
            var clauses: [String] = []
            var arguments = StatementArguments()
            if let deviceID = query.deviceID {
                clauses.append("device_id = ?")
                arguments += [deviceID]
            }
            if let capability = query.capability {
                clauses.append("capability = ?")
                arguments += [capability]
            }
            if let since = query.since {
                clauses.append("observed_at >= ?")
                arguments += [StoreTimestamp.string(from: since)]
            }
            if let until = query.until {
                clauses.append("observed_at < ?")
                arguments += [StoreTimestamp.string(from: until)]
            }
            if let kinds = query.kinds, kinds.isEmpty == false {
                let sorted = kinds.map(\.rawValue).sorted()
                clauses.append("kind IN (\(Array(repeating: "?", count: sorted.count).joined(separator: ", ")))")
                arguments += StatementArguments(sorted)
            }
            if let cursor = query.cursor {
                let observed = StoreTimestamp.string(from: cursor.observedAt)
                clauses.append("(observed_at < ? OR (observed_at = ? AND id < ?))")
                arguments += [observed, observed, cursor.id]
            }
            let filter = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            arguments += [max(0, query.limit)]
            return try Row.fetchAll(db, sql: """
            SELECT id, device_id, capability, value, previous, kind, observed_at FROM device_state_log
            \(filter)
            ORDER BY observed_at DESC, id DESC LIMIT ?
            """, arguments: arguments).map(DeviceLogEntry.init(row:))
        }
    }

    /// The newest row for one device and capability, of any kind — the seed for the next row's `previous`.
    func latest(deviceID: String, capability: String) async throws -> DeviceLogEntry? {
        try await entries(matching: DeviceLogQuery(deviceID: deviceID, capability: capability, limit: 1)).first
    }

    /// Row count, size and span of the log.
    func stats() async throws -> DeviceLogStats {
        try await database.read { db in
            let row = try Row.fetchOne(db, sql: """
            SELECT COUNT(*) AS rows, COALESCE(SUM(\(Self.rowBytesSQL)), 0) AS bytes,
                MIN(observed_at) AS oldest, MAX(observed_at) AS newest
            FROM device_state_log
            """)
            return DeviceLogStats(
                rows: row?["rows"] ?? 0,
                bytes: row?["bytes"] ?? 0,
                oldest: (row?["oldest"] as String?).flatMap(StoreTimestamp.date(from:)),
                newest: (row?["newest"] as String?).flatMap(StoreTimestamp.date(from:))
            )
        }
    }
}

// MARK: - Device cache

public extension DeviceLogRepository {
    /// Inserts or updates each device's cache row in one transaction. An update replaces every column except
    /// `last_seen` and `home_id` when the new row has none, and clears `removed_at`: a device in the hub's list is
    /// present. A device's home never changes (HomeKit moves an accessory only by re-adding it, ADR 0041 §7), so a
    /// row without one keeps the stored home.
    func upsertDevices(_ rows: [DeviceCacheRow]) async throws {
        guard rows.isEmpty == false else { return }
        try await database.write { db in
            let statement = try db.makeStatement(sql: """
            INSERT INTO devices_cache
                (id, backend, name, room, type, capabilities, capability_names, last_seen, reachable, removed_at,
                home_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?)
            ON CONFLICT (id) DO UPDATE SET
                backend = excluded.backend, name = excluded.name, room = excluded.room, type = excluded.type,
                capabilities = excluded.capabilities, capability_names = excluded.capability_names,
                last_seen = COALESCE(excluded.last_seen, devices_cache.last_seen),
                reachable = excluded.reachable, removed_at = NULL,
                home_id = COALESCE(excluded.home_id, devices_cache.home_id)
            """)
            for row in rows {
                try statement.execute(arguments: [
                    row.id, row.backend, row.name, row.room, row.type, row.capabilities, row.capabilityNamesText,
                    row.lastSeen.map(StoreTimestamp.string(from:)), row.reachable, row.homeID?.rawValue,
                ])
            }
        }
    }

    /// The home of every cached device that has one, removed devices included, by device id: what
    /// `FlowValidationContext.deviceHomes` and the home assignment read while HomeKit is not connected
    /// (ADR 0041 §4, §10).
    func deviceHomes() async throws -> [String: HomeID] {
        try await database.read { db in
            var homes: [String: HomeID] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT id, home_id FROM devices_cache WHERE home_id IS NOT NULL") {
                homes[row["id"]] = HomeID(row["home_id"] as String)
            }
            return homes
        }
    }

    /// Marks a device as removed from the home at `date` (and unreachable) without deleting its cache row, so
    /// its history keeps a name and room. Returns `false` when the cache has no such device.
    @discardableResult
    func markRemoved(_ id: String, at date: Date) async throws -> Bool {
        try await database.write { db in
            try db.execute(
                sql: "UPDATE devices_cache SET removed_at = ?, reachable = 0 WHERE id = ?",
                arguments: [StoreTimestamp.string(from: date), id]
            )
            return db.changesCount > 0
        }
    }

    /// Records a reachability change on a cached device: sets `reachable` and moves `last_seen` to `date`.
    /// Returns `false` (and changes nothing) when the cache has no such device.
    @discardableResult
    func setReachable(_ id: String, reachable: Bool, at date: Date) async throws -> Bool {
        try await database.write { db in
            try db.execute(
                sql: "UPDATE devices_cache SET reachable = ?, last_seen = ? WHERE id = ?",
                arguments: [reachable, StoreTimestamp.string(from: date), id]
            )
            return db.changesCount > 0
        }
    }

    /// Cached devices by name, then id; removed ones only when `includingRemoved`.
    func devices(includingRemoved: Bool = false) async throws -> [DeviceCacheRow] {
        try await database.read { db in
            let filter = includingRemoved ? "" : "WHERE removed_at IS NULL"
            return try Row.fetchAll(db, sql: "SELECT * FROM devices_cache \(filter) ORDER BY name, id")
                .map(DeviceCacheRow.init(row:))
        }
    }

    /// The name the cache last saw for the device `id`, removed or not (D-94 "No longer in this Home" with its
    /// last known name); `nil` when the cache never saw it or the name is blank. One primary-key read.
    func lastKnownName(of id: String) async throws -> String? {
        try await database.read { db in
            let name = try String.fetchOne(db, sql: "SELECT name FROM devices_cache WHERE id = ?", arguments: [id])
            let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// HomeKit's characteristic names across every cached device, removed ones included, keyed by capability
    /// slug (D-71). A slug two devices name differently keeps the name of the device present in the home, then
    /// the one seen most recently. Callers holding live devices let those names win over this map.
    func capabilityNames() async throws -> [String: String] {
        try await database.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT capability_names FROM devices_cache WHERE capability_names <> '{}'
            ORDER BY removed_at IS NULL, last_seen, id
            """)
            var names: [String: String] = [:]
            for row in rows {
                let text: String = row["capability_names"]
                guard let decoded = DeviceCacheRow.decodeNames(text) else {
                    throw FlowStoreError.invalidStoredValue(
                        table: "devices_cache",
                        column: "capability_names",
                        value: text
                    )
                }
                names.merge(decoded) { _, later in later }
            }
            return names
        }
    }
}

// MARK: - Retention

public extension DeviceLogRepository {
    /// Deletes every row observed before `cutoff`, then the oldest remaining rows until the log fits in
    /// `maxBytes`, in one transaction (ADR 0030 §4, same shape as ``RunRepository/prune(olderThan:maxBytes:)``).
    ///
    /// Size is ``rowBytesSQL`` summed over all rows: the byte length of the text columns a row stores. It is a
    /// proxy for the file's size (no per-row overhead or index pages, and SQLite does not shrink the file
    /// without a `VACUUM`), chosen over `dbstat` because that virtual table is a compile-time option.
    @discardableResult
    func prune(olderThan cutoff: Date, maxBytes: Int) async throws -> DeviceLogPruneResult {
        let stamp = StoreTimestamp.string(from: cutoff)
        return try await database.write { db in
            try db.execute(sql: "DELETE FROM device_state_log WHERE observed_at < ?", arguments: [stamp])
            var rowsDeleted = db.changesCount
            var remaining = try Self.totalBytes(db)
            if remaining > maxBytes, let boundary = try Self.oldestRows(freeing: remaining - maxBytes, db: db) {
                try db.execute(
                    sql: "DELETE FROM device_state_log WHERE observed_at < ? OR (observed_at = ? AND id <= ?)",
                    arguments: [boundary.observedAt, boundary.observedAt, boundary.id]
                )
                rowsDeleted += db.changesCount
                remaining -= boundary.bytes
            }
            return DeviceLogPruneResult(rowsDeleted: rowsDeleted, remainingBytes: remaining)
        }
    }

    /// ``prune(olderThan:maxBytes:)`` with the limits from settings (``SettingsKey/deviceLogRetentionDays``,
    /// ``SettingsKey/deviceLogMaxBytes``), measured back from `now`. Runs whether or not recording is enabled,
    /// so turning the log off still lets old rows age out.
    @discardableResult
    func applyRetention(now: Date = Date()) async throws -> DeviceLogPruneResult {
        let days = try await database.deviceLogRetentionDays()
        let maxBytes = try await database.deviceLogMaxBytes()
        return try await prune(olderThan: now.addingTimeInterval(-Double(days) * 86400), maxBytes: maxBytes)
    }
}

extension DeviceLogRepository {
    /// The size of one `device_state_log` row: byte lengths of its text columns (`CAST AS BLOB` counts bytes,
    /// a plain `length` of `TEXT` counts characters).
    static let rowBytesSQL = ["device_id", "capability", "value", "previous", "observed_at"]
        .map { "COALESCE(length(CAST(\($0) AS BLOB)), 0)" }
        .joined(separator: " + ")

    static func totalBytes(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COALESCE(SUM(\(rowBytesSQL)), 0) FROM device_state_log") ?? 0
    }

    /// The last row (in `observed_at, id` order) of the oldest prefix that frees at least the asked bytes.
    struct PruneBoundary {
        var observedAt: String
        var id: Int64
        /// Bytes of the prefix, this row included.
        var bytes: Int
    }

    /// The newest row of the oldest-first prefix whose sizes add up to at least `bytesToFree`, and that sum.
    static func oldestRows(freeing bytesToFree: Int, db: Database) throws -> PruneBoundary? {
        let cursor = try Row.fetchCursor(db, sql: """
        SELECT id, observed_at, \(rowBytesSQL) AS bytes FROM device_state_log ORDER BY observed_at, id
        """)
        var freed = 0
        var boundary: PruneBoundary?
        while freed < bytesToFree, let row = try cursor.next() {
            freed += row["bytes"] as Int
            boundary = PruneBoundary(observedAt: row["observed_at"], id: row["id"], bytes: freed)
        }
        return boundary
    }
}
