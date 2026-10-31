import FlowEngine
import Foundation

/// A DAL entity: "a stable ID, name, room, type, and a set of typed Capabilities" (PRD §6 "Device").
///
/// `state` is keyed by each capability's string form (`Capability.stringValue`) rather than by the
/// `Capability` enum itself, so it round-trips the fixture/export shape used throughout Phase 0
/// (`mockups/shared/sample-flow.js` `DEVICES`) and `Fixtures/devices.json` (Phase 1): `{ "on_off":
/// true, "brightness": 60, … }`.
public struct Device: Identifiable, Sendable, Hashable {
    public var id: DeviceID
    public var backend: String
    public var name: String
    public var room: String?
    public var type: DeviceType
    public var capabilities: [Capability]
    public var reachable: Bool
    public var lastSeen: Date?
    public var state: [String: JSONValue]
    /// The backend's own names for capabilities it could not map, keyed by capability slug
    /// (`Capability.stringValue`, e.g. `custom(0000000D-0000-1000-8000-0026BB765291)`): HomeKit's
    /// `localizedDescription` or the metadata's manufacturer description (D-71). Empty when none is known;
    /// read through `Capability.displayName(in:)`.
    public var capabilityNames: [String: String]

    public init(
        id: DeviceID,
        backend: String,
        name: String,
        room: String?,
        type: DeviceType,
        capabilities: [Capability],
        reachable: Bool,
        lastSeen: Date?,
        state: [String: JSONValue],
        capabilityNames: [String: String] = [:]
    ) {
        self.id = id
        self.backend = backend
        self.name = name
        self.room = room
        self.type = type
        self.capabilities = capabilities
        self.reachable = reachable
        self.lastSeen = lastSeen
        self.state = state
        self.capabilityNames = capabilityNames
    }

    /// The device's last-known value for `capability`, if it has reported one.
    public func value(of capability: Capability) -> JSONValue? {
        state[capability.stringValue]
    }

    /// The capability's name as people read it on this device: the backend's own name when it gave one,
    /// else `Capability.displayName`.
    public func displayName(of capability: Capability) -> String {
        capability.displayName(in: capabilityNames)
    }
}

// MARK: - Codable

extension Device: Codable {
    enum CodingKeys: String, CodingKey {
        case id, backend, name, room, type, capabilities, reachable, state
        case lastSeen = "last_seen"
        case capabilityNames = "capability_names"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(DeviceID.self, forKey: .id)
        backend = try container.decode(String.self, forKey: .backend)
        name = try container.decode(String.self, forKey: .name)
        room = try container.decodeIfPresent(String.self, forKey: .room)
        type = try container.decode(DeviceType.self, forKey: .type)
        capabilities = try container.decode([Capability].self, forKey: .capabilities)
        reachable = try container.decode(Bool.self, forKey: .reachable)
        state = try container.decodeIfPresent([String: JSONValue].self, forKey: .state) ?? [:]
        capabilityNames = try container.decodeIfPresent([String: String].self, forKey: .capabilityNames) ?? [:]
        if let raw = try container.decodeIfPresent(String.self, forKey: .lastSeen) {
            guard let date = Device.parseISO8601(raw) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .lastSeen,
                    in: container,
                    debugDescription: "Invalid ISO-8601 date \"\(raw)\""
                )
            }
            lastSeen = date
        } else {
            lastSeen = nil
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(backend, forKey: .backend)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(room, forKey: .room)
        try container.encode(type, forKey: .type)
        try container.encode(capabilities, forKey: .capabilities)
        try container.encode(reachable, forKey: .reachable)
        try container.encode(state, forKey: .state)
        if !capabilityNames.isEmpty {
            try container.encode(capabilityNames, forKey: .capabilityNames)
        }
        if let lastSeen {
            try container.encode(Device.formatISO8601(lastSeen), forKey: .lastSeen)
        }
    }

    /// Parses an ISO-8601 timestamp, tolerating either presence or absence of fractional seconds
    /// (the fixture uses `2026-09-18T19:42:08-05:00`, with none).
    private static func parseISO8601(_ string: String) -> Date? {
        let withFractionalSeconds = ISO8601DateFormatter()
        withFractionalSeconds.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractionalSeconds.date(from: string) {
            return date
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    private static func formatISO8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
