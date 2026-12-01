// DeviceLogRecords — one row of `device_state_log` and one of `devices_cache` (PRD §9.1, ADR 0030; v005).
import FlowEngine
import Foundation
import GRDB

/// One recorded device event: a row of `device_state_log` (ADR 0030 §1).
///
/// Plain values only: FlowStore does not import DeviceKit, so the recorder in FlowServices maps a
/// `DeviceEvent` onto this. `deviceID` is the backend's identifier, `capability` its raw name.
public struct DeviceLogEntry: Sendable, Hashable {
    /// What produced the row (`device_state_log.kind`).
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        /// A capability changed value (`stateChanged`).
        case state
        /// The device became reachable or unreachable; capability `reachable`, value `true`/`false`.
        case reachability
        /// The device joined the home; `value` holds its name snapshot.
        case added
        /// The device left the home; `value` holds its name snapshot.
        case removed
    }

    /// The row id; `nil` until the entry has been appended.
    public var id: Int64?
    public var deviceID: String
    public var capability: String
    public var value: JSONValue
    /// The value before this change; `nil` when unknown or not applicable (not the same as `.null`).
    public var previous: JSONValue?
    public var kind: Kind
    /// Stored at millisecond precision (``StoreTimestamp``).
    public var observedAt: Date

    public init(
        id: Int64? = nil,
        deviceID: String,
        capability: String,
        value: JSONValue,
        previous: JSONValue? = nil,
        kind: Kind = .state,
        observedAt: Date
    ) {
        self.id = id
        self.deviceID = deviceID
        self.capability = capability
        self.value = value
        self.previous = previous
        self.kind = kind
        self.observedAt = observedAt
    }

    /// Reads a full `device_state_log` row; throws ``FlowStoreError/invalidStoredValue(table:column:value:)``
    /// for a row edited outside Sereno.
    init(row: Row) throws {
        let table = "device_state_log"
        let valueText: String = row["value"]
        guard let value = JSONValue.fromDatabaseValue(valueText.databaseValue) else {
            throw FlowStoreError.invalidStoredValue(table: table, column: "value", value: valueText)
        }
        var previous: JSONValue?
        if let previousText = row["previous"] as String? {
            guard let decoded = JSONValue.fromDatabaseValue(previousText.databaseValue) else {
                throw FlowStoreError.invalidStoredValue(table: table, column: "previous", value: previousText)
            }
            previous = decoded
        }
        try self.init(
            id: row["id"],
            deviceID: row["device_id"],
            capability: row["capability"],
            value: value,
            previous: previous,
            kind: StoredValue.value(Kind.self, row["kind"], table, "kind"),
            observedAt: StoredValue.date(row["observed_at"], table, "observed_at")
        )
    }
}

/// A position in the log's ordering (`observed_at DESC, id DESC`): the key of the last row of a page.
public struct DeviceLogCursor: Sendable, Hashable {
    public let observedAt: Date
    /// Breaks ties between rows observed in the same millisecond.
    public let id: Int64

    public init(observedAt: Date, id: Int64) {
        self.observedAt = observedAt
        self.id = id
    }

    /// The cursor that resumes after `entry`, or `nil` for an entry that was never appended.
    public init?(entry: DeviceLogEntry) {
        guard let id = entry.id else { return nil }
        self.init(observedAt: entry.observedAt, id: id)
    }
}

/// One row of `devices_cache`: what the home looked like the last time Sereno saw each device, so names and
/// rooms exist before the backend connects and after a device is removed (ADR 0030 §3).
public struct DeviceCacheRow: Sendable, Hashable {
    /// The backend's identifier (a HomeKit UUID string); primary key.
    public var id: String
    public var backend: String
    public var name: String
    public var room: String?
    public var type: String
    /// The device's capabilities as the recorder encodes them; any JSON (default `[]`).
    public var capabilities: JSONValue
    /// HomeKit's own names for the device's unmapped characteristics, keyed by capability slug
    /// (`custom(<UUID>)`); empty when the accessory names none (v007, D-71).
    public var capabilityNames: [String: String]
    public var lastSeen: Date?
    public var reachable: Bool
    /// When the device left the home; `nil` while it is present. Set by
    /// ``DeviceLogRepository/markRemoved(_:at:)``, cleared by ``DeviceLogRepository/upsertDevices(_:)``.
    public var removedAt: Date?
    /// The HomeKit home the device is in (v013, ADR 0041 §1); `nil` for a backend without homes, or until the hub
    /// next reports the device.
    public var homeID: HomeID?

    public init(
        id: String,
        backend: String,
        name: String,
        room: String? = nil,
        type: String,
        capabilities: JSONValue = .array([]),
        capabilityNames: [String: String] = [:],
        lastSeen: Date? = nil,
        reachable: Bool = false,
        removedAt: Date? = nil,
        homeID: HomeID? = nil
    ) {
        self.id = id
        self.backend = backend
        self.name = name
        self.room = room
        self.type = type
        self.capabilities = capabilities
        self.capabilityNames = capabilityNames
        self.lastSeen = lastSeen
        self.reachable = reachable
        self.removedAt = removedAt
        self.homeID = homeID
    }

    init(row: Row) throws {
        let table = "devices_cache"
        let capabilitiesText: String = row["capabilities"]
        guard let capabilities = JSONValue.fromDatabaseValue(capabilitiesText.databaseValue) else {
            throw FlowStoreError.invalidStoredValue(table: table, column: "capabilities", value: capabilitiesText)
        }
        // Absent before v007 (a database read mid-migration, as the v005 tests do): no names.
        let namesText = row["capability_names"] as String? ?? "{}"
        guard let names = Self.decodeNames(namesText) else {
            throw FlowStoreError.invalidStoredValue(table: table, column: "capability_names", value: namesText)
        }
        try self.init(
            id: row["id"],
            backend: row["backend"],
            name: row["name"],
            room: row["room"],
            type: row["type"],
            capabilities: capabilities,
            capabilityNames: names,
            lastSeen: (row["last_seen"] as String?).map { try StoredValue.date($0, table, "last_seen") },
            reachable: row["reachable"],
            removedAt: (row["removed_at"] as String?).map { try StoredValue.date($0, table, "removed_at") },
            // Absent before v013: no home.
            homeID: (row["home_id"] as String?).map(HomeID.init)
        )
    }
}

extension DeviceCacheRow {
    /// `capabilityNames` as the JSON object text stored in `devices_cache.capability_names` (keys sorted).
    var capabilityNamesText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(capabilityNames) else { return "{}" }
        return String(bytes: data, encoding: .utf8) ?? "{}"
    }

    /// A stored `capability_names` value; `nil` unless it is a JSON object of strings.
    static func decodeNames(_ text: String) -> [String: String]? {
        try? JSONDecoder().decode([String: String].self, from: Data(text.utf8))
    }
}
