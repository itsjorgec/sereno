import FlowEngine
import Foundation

/// A normalized, backend-agnostic device feature (PRD §12: "`Capability` is a closed enum of
/// normalized capabilities … each with a value type and unit"). Closed except for `custom`, which
/// lets an unmapped HomeKit characteristic (or any backend's unmapped feature) surface as
/// `custom("<id>")` "so nothing is inaccessible" (PRD §12).
public enum Capability: Sendable, Hashable {
    case onOff
    case brightness
    case colorTemperature
    case colorHSB
    case temperature
    case humidity
    case motion
    case contact
    case occupancy
    case lock
    case targetPosition
    case currentPosition
    case battery
    case powerState
    case airQuality
    case co2
    case lightLevel
    case leak
    case smoke
    case button
    case custom(String)

    /// Every standard (non-`custom`) capability, in PRD §12 order. `Capability` cannot conform to
    /// `CaseIterable` itself (`custom` carries an associated value), so this is the CaseIterable-ish
    /// stand-in used by tests and by anything that needs to enumerate the known set.
    public static let standard: [Capability] = [
        .onOff, .brightness, .colorTemperature, .colorHSB, .temperature, .humidity,
        .motion, .contact, .occupancy, .lock, .targetPosition, .currentPosition,
        .battery, .powerState, .airQuality, .co2, .lightLevel, .leak, .smoke, .button,
    ]

    /// Parses the PRD/mockup string spelling: `"on_off"`, `"color_hsb"`, …, or `"custom(<id>)"`
    /// (`mockups/shared/sample-flow.js` `DEVICES`/`CAPABILITY_META`).
    public init?(string: String) {
        if let match = Capability.standard.first(where: { $0.stringValue == string }) {
            self = match
            return
        }
        guard string.hasPrefix("custom("), string.hasSuffix(")") else { return nil }
        let id = String(string.dropFirst("custom(".count).dropLast())
        self = .custom(id)
    }

    /// The PRD/mockup string spelling of this capability.
    public var stringValue: String {
        switch self {
        case .onOff: "on_off"
        case .brightness: "brightness"
        case .colorTemperature: "color_temperature"
        case .colorHSB: "color_hsb"
        case .temperature: "temperature"
        case .humidity: "humidity"
        case .motion: "motion"
        case .contact: "contact"
        case .occupancy: "occupancy"
        case .lock: "lock"
        case .targetPosition: "target_position"
        case .currentPosition: "current_position"
        case .battery: "battery"
        case .powerState: "power_state"
        case .airQuality: "air_quality"
        case .co2: "co2"
        case .lightLevel: "light_level"
        case .leak: "leak"
        case .smoke: "smoke"
        case .button: "button"
        case let .custom(id): "custom(\(id))"
        }
    }

    /// The shape of values this capability reads and (when writable) accepts, from
    /// `CAPABILITY_META` in `mockups/shared/sample-flow.js`, extended with `.event`/`.any` for
    /// `button`/`custom` (not present in the mockup metadata, which only covers UI-rendered types).
    /// The capability's name as people read it ("On / off", "Color temperature", "CO₂"); an unnamed
    /// characteristic reads "Characteristic " and the first 8 characters of its id, upper-cased
    /// ("Characteristic 1B1515F2", D-89). Every layer — pickers, payloads, notifications — uses this one table.
    public var displayName: String {
        switch self {
        case .onOff: "On / off"
        case .brightness: "Brightness"
        case .colorTemperature: "Color temperature"
        case .colorHSB: "Color"
        case .temperature: "Temperature"
        case .humidity: "Humidity"
        case .motion: "Motion"
        case .contact: "Contact"
        case .occupancy: "Occupancy"
        case .lock: "Lock"
        case .targetPosition: "Target position"
        case .currentPosition: "Current position"
        case .battery: "Battery"
        case .powerState: "Power state"
        case .airQuality: "Air quality"
        case .co2: "CO₂"
        case .lightLevel: "Light level"
        case .leak: "Leak"
        case .smoke: "Smoke"
        case .button: "Button"
        case let .custom(id): "Characteristic " + id.prefix(8).uppercased()
        }
    }

    /// The name a backend gave this capability, looked up by slug in `names` (`Device.capabilityNames`), trimmed;
    /// `displayName` when it gave none (D-71). HomeKit's adapter records names only for the characteristics it
    /// could not map, so in practice only `custom(…)` capabilities have one.
    public func displayName(in names: [String: String]) -> String {
        guard let name = names[stringValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty
        else {
            return displayName
        }
        return name
    }

    /// Whether this is an unmapped vendor characteristic (`custom(…)`, D-43).
    public var isVendor: Bool {
        if case .custom = self {
            return true
        }
        return false
    }

    public var valueKind: ValueKind {
        switch self {
        case .onOff: .boolean
        case .brightness: .number(unit: "%", min: 0, max: 100)
        case .colorTemperature: .number(unit: "K", min: nil, max: nil)
        case .colorHSB: .object
        case .temperature: .number(unit: "°C", min: nil, max: nil)
        case .humidity: .number(unit: "%", min: nil, max: nil)
        case .motion: .boolean
        case .contact: .enumeration(["open", "closed"])
        case .occupancy: .boolean
        case .lock: .enumeration(["secured", "unsecured", "jammed", "unknown"])
        case .targetPosition: .enumeration(["open", "closed"])
        case .currentPosition: .enumeration(["open", "closed", "opening", "closing", "stopped"])
        case .battery: .number(unit: "%", min: nil, max: nil)
        case .powerState: .enumeration(["on", "off"])
        case .airQuality: .enumeration(["excellent", "good", "fair", "inferior", "poor"])
        case .co2: .number(unit: "ppm", min: nil, max: nil)
        case .lightLevel: .number(unit: "lux", min: nil, max: nil)
        case .leak: .boolean
        case .smoke: .boolean
        case .button: .event
        case .custom: .any
        }
    }

    /// Whether the Devices view's manual control panel may write this capability
    /// (DESIGN.md §10 D-31: `on_off, brightness, color_temperature, color_hsb, lock, target_position`).
    /// Connection state and per-device reachability are independent of writability (D-36).
    public var isWritable: Bool {
        switch self {
        case .onOff, .brightness, .colorTemperature, .colorHSB, .lock, .targetPosition: true
        default: false
        }
    }

    /// Type-checks `value` against `valueKind`: booleans/objects by JSON type, numbers by type and
    /// (when given) `min`/`max`, enumerations by string membership. `.event` and `.any` accept any
    /// value — `button`'s event payload shape isn't specified anywhere in the PRD/mockups, so it is
    /// treated like `.any` here (see the DeviceKit report's "Decisions needed").
    public func validate(_ value: JSONValue) -> Bool {
        switch valueKind {
        case .boolean:
            value.boolValue != nil
        case let .number(_, min, max):
            if let number = value.doubleValue {
                (min.map { number >= $0 } ?? true) && (max.map { number <= $0 } ?? true)
            } else {
                false
            }
        case let .enumeration(values):
            value.stringValue.map(values.contains) ?? false
        case .object:
            value.objectValue != nil
        case .event, .any:
            true
        }
    }
}

public extension Capability {
    /// The value shape for a `Capability` (PRD §12 "each with a value type and unit"; table sourced
    /// from `CAPABILITY_META` in `mockups/shared/sample-flow.js`).
    enum ValueKind: Sendable, Hashable {
        case boolean
        case number(unit: String?, min: Double?, max: Double?)
        case enumeration([String])
        case object
        case event
        case any
    }
}

// MARK: - Codable

extension Capability: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = Capability(string: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown capability \"\(raw)\"")
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stringValue)
    }
}
