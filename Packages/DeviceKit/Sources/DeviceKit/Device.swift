import FlowEngine
import Foundation

/// A DAL entity: "a stable ID, name, home, room, type, and a set of typed Capabilities" (PRD §6 "Device",
/// ADR 0041 §1).
///
/// `state` is keyed by each capability's string form (`Capability.stringValue`) rather than by the
/// `Capability` enum itself, so it round-trips the fixture/export shape used throughout Phase 0
/// (`mockups/shared/sample-flow.js` `DEVICES`) and `Fixtures/devices.json` (Phase 1): `{ "on_off":
/// true, "brightness": 60, … }`.
public struct Device: Identifiable, Sendable, Hashable {
    public var id: DeviceID
    public var backend: String
    public var name: String
    /// The home the device belongs to (ADR 0041 §1), `nil` for a backend without homes. Not in `Codable`, like
    /// `hardware`: home ids and names are user data that never reach exports (ADR 0041 §11); FlowStore keeps the id
    /// in `devices_cache.home_id` itself. Part of `Hashable`, so a renamed home makes the device differ.
    public var home: HomeRef?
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
    /// What the backend says about the hardware (manufacturer, model, firmware), shown only on the device page.
    /// `nil` when the backend reported none. It is deliberately not part of `Codable` (see `CodingKeys`), so it never
    /// reaches the device cache, exports, backups, diagnostics or Flow events; it is part of `Hashable`, so a firmware
    /// update makes the device differ (a structural `deviceAdded` upsert, never a `stateChanged`).
    public var hardware: Hardware?
    /// Writable capabilities (`Capability.isWritable`, D-109) that this device's own implementation cannot write:
    /// HomeKit marks every characteristic behind them read-only (D-113, `HomeKitMappedDevice.readOnlyCapabilities`).
    /// It also holds every `custom(…)` capability whose characteristic HomeKit marks read-only, so a Writable alias
    /// cannot override HomeKit's flag (ADR 0037 §3). The Devices view shows them "Read only" and a Device Action on
    /// them fails before writing. Empty for most devices; coded as `read_only_capabilities` only when non-empty, so
    /// older caches and fixtures decode as empty.
    public var readOnlyCapabilities: Set<Capability>
    /// What this device says about the numbers its numeric capabilities take (min, max, step), in the stored unit;
    /// the HomeKit mapping fills it from each characteristic's metadata (`HomeKitMapping.ranges`, ADR 0034 §6). The
    /// device page's sliders take it (D-115); writes still snap in the backend. Empty when nothing is known; coded as
    /// `capability_ranges` (an object keyed by slug) only when non-empty, like `read_only_capabilities`.
    public var capabilityRanges: [Capability: CapabilityRange]
    /// HomeKit's metadata (format, range, step, units, valid values) for each `custom(…)` capability, keyed by
    /// capability; the alias sheet starts its defaults from it (ADR 0037 §1, `CapabilityAlias.defaultKind(for:)`).
    /// Not in `Codable`, like `hardware`: it returns with each enumeration.
    public var characteristicMetadata: [Capability: HAPMetadata]
    /// The owner's alias of each `custom(…)` capability this device reports, keyed by capability. Filled only by
    /// `CapabilityAliasTable.apply(to:)` (the hub does it for every device it hands out, ADR 0037 §7); not in
    /// `Codable`, so it never reaches the device cache, exports, backups or diagnostics.
    public internal(set) var capabilityAliases: [Capability: CapabilityAlias]
    /// Standard capability → the `custom(…)` capability whose treated alias gives this device that capability
    /// (ADR 0037 §2). Every key is also in `capabilities`. Filled only by `CapabilityAliasTable.apply(to:)`; not in
    /// `Codable`.
    public internal(set) var aliasedCapabilities: [Capability: Capability]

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
        capabilityNames: [String: String] = [:],
        hardware: Hardware? = nil,
        readOnlyCapabilities: Set<Capability> = [],
        capabilityRanges: [Capability: CapabilityRange] = [:],
        characteristicMetadata: [Capability: HAPMetadata] = [:],
        home: HomeRef? = nil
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
        self.hardware = hardware.flatMap { $0.isEmpty ? nil : $0 }
        self.readOnlyCapabilities = readOnlyCapabilities
        self.capabilityRanges = capabilityRanges.filter { !$0.value.isEmpty }
        self.characteristicMetadata = characteristicMetadata
        self.home = home
        capabilityAliases = [:]
        aliasedCapabilities = [:]
    }

    /// Whether a Flow or the Devices view may write `capability` on this device: the device has it, it is one of
    /// the writable capabilities (D-109), and this device does not mark it read-only (D-113). A `custom(…)`
    /// capability is writable only through an alias with Writable on, and never when HomeKit marks it read-only; a
    /// treated standard capability is writable when it is a writable capability and its custom is (ADR 0037 §3).
    public func canWrite(_ capability: Capability) -> Bool {
        if let custom = aliasedCapabilities[capability] {
            return capability.isWritable && canWrite(custom)
        }
        if capability.isVendor {
            return capabilityAliases[capability]?.writable == true && capabilities.contains(capability)
                && !readOnlyCapabilities.contains(capability)
        }
        return capability.isWritable && capabilities.contains(capability) && !readOnlyCapabilities.contains(capability)
    }

    /// The device's last-known value for `capability`, if it has reported one; a treated standard capability reads
    /// its custom's value (ADR 0037 §2: `state` keeps the slug the backend reported).
    public func value(of capability: Capability) -> JSONValue? {
        state[capability.stringValue] ?? aliasedCapabilities[capability].flatMap { state[$0.stringValue] }
    }

    /// The device's own range for `capability`, `nil` when it reported none; else a Number alias's min, max and step.
    public func range(of capability: Capability) -> CapabilityRange? {
        capabilityRanges[capability] ?? alias(for: capability)?.range
    }

    /// The capability's name as people read it on this device: the owner's alias for a `custom(…)` capability
    /// (ADR 0037 §7), else the backend's own name when it gave one, else `Capability.displayName`. A treated
    /// standard capability keeps its standard name.
    public func displayName(of capability: Capability) -> String {
        capabilityAliases[capability]?.name ?? capability.displayName(in: capabilityNames)
    }
}

// MARK: - Aliases (ADR 0037)

public extension Device {
    /// The alias behind `capability`: its own for a `custom(…)` capability, its custom's for a treated standard one.
    func alias(for capability: Capability) -> CapabilityAlias? {
        capabilityAliases[capability] ?? aliasedCapabilities[capability].flatMap { capabilityAliases[$0] }
    }

    /// The slug a backend knows `capability` by: the custom behind a treated standard capability, else itself.
    func backendCapability(for capability: Capability) -> Capability {
        aliasedCapabilities[capability] ?? capability
    }

    /// The standard capability a treated alias gives `custom` on this device, `nil` when it gives none.
    func treatedCapability(for custom: Capability) -> Capability? {
        aliasedCapabilities.first { $0.value == custom }?.key
    }

    /// Whether the owner hid `capability` (ADR 0037 §3): a custom with a Hidden alias, or the standard capability
    /// such an alias is treated as. Display only: the capability stays in `capabilities` and in the device log.
    func isHidden(_ capability: Capability) -> Bool {
        alias(for: capability)?.hidden == true
    }
}

// MARK: - Hardware

public extension Device {
    /// The accessory's own description of itself, as HomeKit caches it (`HMAccessory.manufacturer`, `model`,
    /// `firmwareVersion`). Each part is optional; empty or whitespace-only strings become `nil`. There is no serial
    /// number on purpose: it is an identifier Sereno has no use for.
    struct Hardware: Sendable, Hashable {
        public let manufacturer: String?
        public let model: String?
        public let firmware: String?

        public init(manufacturer: String? = nil, model: String? = nil, firmware: String? = nil) {
            self.manufacturer = Self.clean(manufacturer)
            self.model = Self.clean(model)
            self.firmware = Self.clean(firmware)
        }

        /// No part is known.
        public var isEmpty: Bool {
            manufacturer == nil && model == nil && firmware == nil
        }

        /// `nil` when every part is missing, else the value: what a backend stores on `Device.hardware`.
        public static func make(manufacturer: String?, model: String?, firmware: String?) -> Hardware? {
            let hardware = Hardware(manufacturer: manufacturer, model: model, firmware: firmware)
            return hardware.isEmpty ? nil : hardware
        }

        private static func clean(_ value: String?) -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }
    }
}

// MARK: - Codable

/// `hardware` and `home` are not coded: decoding leaves them `nil` and encoding never writes them.
extension Device: Codable {
    enum CodingKeys: String, CodingKey {
        case id, backend, name, room, type, capabilities, reachable, state
        case lastSeen = "last_seen"
        case capabilityNames = "capability_names"
        case readOnlyCapabilities = "read_only_capabilities"
        case capabilityRanges = "capability_ranges"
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
        readOnlyCapabilities = try container.decodeIfPresent(Set<Capability>.self, forKey: .readOnlyCapabilities) ?? []
        capabilityRanges = try Self.decodeRanges(from: container)
        characteristicMetadata = [:]
        home = nil
        capabilityAliases = [:]
        aliasedCapabilities = [:]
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
        if !readOnlyCapabilities.isEmpty {
            // In `capabilities` order, so the coded form is stable.
            let ordered = capabilities.filter(readOnlyCapabilities.contains)
                + readOnlyCapabilities.filter { !capabilities.contains($0) }.sorted { $0.stringValue < $1.stringValue }
            try container.encode(ordered, forKey: .readOnlyCapabilities)
        }
        if !capabilityRanges.isEmpty {
            let bySlug = Dictionary(uniqueKeysWithValues: capabilityRanges.map { ($0.key.stringValue, $0.value) })
            try container.encode(bySlug, forKey: .capabilityRanges)
        }
        if let lastSeen {
            try container.encode(Device.formatISO8601(lastSeen), forKey: .lastSeen)
        }
    }

    /// `capability_ranges`: slug → range; an unknown slug is a decoding error, as in `read_only_capabilities`, and an
    /// empty range is dropped.
    private static func decodeRanges(
        from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> [Capability: CapabilityRange] {
        guard let bySlug = try container.decodeIfPresent([String: CapabilityRange].self, forKey: .capabilityRanges)
        else { return [:] }
        var ranges: [Capability: CapabilityRange] = [:]
        for (slug, range) in bySlug where !range.isEmpty {
            guard let capability = Capability(string: slug) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .capabilityRanges,
                    in: container,
                    debugDescription: "Unknown capability \"\(slug)\" in capability_ranges"
                )
            }
            ranges[capability] = range
        }
        return ranges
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
