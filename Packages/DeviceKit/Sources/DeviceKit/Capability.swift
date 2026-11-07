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
    // ADR 0034 §2: fans
    case fanSpeed
    case fanDirection
    case oscillate
    case fanMode
    // climate
    case targetTemperature
    case thermostatMode
    case thermostatState
    case heatingThreshold
    case coolingThreshold
    case targetHumidity
    case humidifierThreshold
    case dehumidifierThreshold
    case humidifierMode
    case humidifierState
    // coverings, doors, windows
    case position
    case percentOpen
    case positionState
    case obstructionDetected
    // security, safety, status
    case securitySystem
    case carbonMonoxide
    case carbonMonoxideLevel
    case co2Detected
    case tampered
    case fault
    case lowBattery
    // water
    case inUse
    // air
    case pm25
    case pm10
    case voc
    case custom(String)

    /// Every standard (non-`custom`) capability, in ADR 0034 §3 order (the Controls / Readings order and the
    /// sort rank). `Capability` cannot conform to `CaseIterable` itself (`custom` carries an associated value),
    /// so this is the CaseIterable-ish stand-in used by tests and by anything that needs to enumerate the known set.
    public static let standard: [Capability] = [
        .onOff, .brightness, .colorTemperature, .colorHSB, .temperature, .humidity,
        .motion, .contact, .occupancy, .lock, .targetPosition, .currentPosition,
        .battery, .powerState, .airQuality, .co2, .lightLevel, .leak, .smoke, .button,
        .fanSpeed, .fanDirection, .oscillate, .fanMode,
        .targetTemperature, .thermostatMode, .thermostatState, .heatingThreshold, .coolingThreshold, .targetHumidity,
        .humidifierThreshold, .dehumidifierThreshold, .humidifierMode, .humidifierState,
        .position, .percentOpen, .positionState, .obstructionDetected,
        .securitySystem, .carbonMonoxide, .carbonMonoxideLevel, .co2Detected, .tampered, .fault, .lowBattery,
        .inUse,
        .pm25, .pm10, .voc,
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
        case .fanSpeed: "fan_speed"
        case .fanDirection: "fan_direction"
        case .oscillate: "oscillate"
        case .fanMode: "fan_mode"
        case .targetTemperature: "target_temperature"
        case .thermostatMode: "thermostat_mode"
        case .thermostatState: "thermostat_state"
        case .heatingThreshold: "heating_threshold"
        case .coolingThreshold: "cooling_threshold"
        case .targetHumidity: "target_humidity"
        case .humidifierThreshold: "humidifier_threshold"
        case .dehumidifierThreshold: "dehumidifier_threshold"
        case .humidifierMode: "humidifier_mode"
        case .humidifierState: "humidifier_state"
        case .position: "position"
        case .percentOpen: "percent_open"
        case .positionState: "position_state"
        case .obstructionDetected: "obstruction_detected"
        case .securitySystem: "security_system"
        case .carbonMonoxide: "carbon_monoxide"
        case .carbonMonoxideLevel: "carbon_monoxide_level"
        case .co2Detected: "co2_detected"
        case .tampered: "tampered"
        case .fault: "fault"
        case .lowBattery: "low_battery"
        case .inUse: "in_use"
        case .pm25: "pm2_5"
        case .pm10: "pm10"
        case .voc: "voc"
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
        case .fanSpeed: "Fan speed"
        case .fanDirection: "Fan direction"
        case .oscillate: "Oscillate"
        case .fanMode: "Fan mode"
        case .targetTemperature: "Target temperature"
        case .thermostatMode: "Thermostat mode"
        case .thermostatState: "Thermostat state"
        case .heatingThreshold: "Heating threshold"
        case .coolingThreshold: "Cooling threshold"
        case .targetHumidity: "Target humidity"
        case .humidifierThreshold: "Humidifier threshold"
        case .dehumidifierThreshold: "Dehumidifier threshold"
        case .humidifierMode: "Humidifier mode"
        case .humidifierState: "Humidifier state"
        case .position: "Position"
        case .percentOpen: "Percent open"
        case .positionState: "Position state"
        case .obstructionDetected: "Obstruction detected"
        case .securitySystem: "Security system"
        case .carbonMonoxide: "Carbon monoxide"
        case .carbonMonoxideLevel: "Carbon monoxide level"
        case .co2Detected: "CO₂ detected"
        case .tampered: "Tampered"
        case .fault: "Fault"
        case .lowBattery: "Low battery"
        case .inUse: "In use"
        case .pm25: "PM2.5"
        case .pm10: "PM10"
        case .voc: "VOC"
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
        case .fanSpeed: .number(unit: "%", min: 0, max: 100)
        case .fanDirection: .enumeration(["clockwise", "counter_clockwise"])
        case .oscillate: .boolean
        case .fanMode: .enumeration(["manual", "auto"])
        case .targetTemperature: .number(unit: "°C", min: 10, max: 38)
        case .thermostatMode: .enumeration(["off", "heat", "cool", "auto"])
        case .thermostatState: .enumeration(["off", "idle", "heating", "cooling"])
        case .heatingThreshold: .number(unit: "°C", min: 0, max: 25)
        case .coolingThreshold: .number(unit: "°C", min: 10, max: 35)
        case .targetHumidity, .humidifierThreshold, .dehumidifierThreshold: .number(unit: "%", min: 0, max: 100)
        case .humidifierMode: .enumeration(["auto", "humidify", "dehumidify"])
        case .humidifierState: .enumeration(["off", "idle", "humidifying", "dehumidifying"])
        case .position, .percentOpen: .number(unit: "%", min: 0, max: 100)
        case .positionState: .enumeration(["closing", "opening", "stopped"])
        case .obstructionDetected: .boolean
        case .securitySystem: .enumeration(["home", "away", "night", "off", "triggered"])
        case .carbonMonoxide: .boolean
        case .carbonMonoxideLevel: .number(unit: "ppm", min: nil, max: nil)
        case .co2Detected, .tampered, .fault, .lowBattery, .inUse: .boolean
        case .pm25, .pm10, .voc: .number(unit: "µg/m³", min: nil, max: nil)
        case .custom: .any
        }
    }

    /// Whether a Flow or the Devices view may write this capability: the twenty of D-109 (ADR 0034 §2), which
    /// supersedes D-31's six. A device's own HomeKit implementation may still mark one read-only
    /// (`HomeKitMappedDevice.isWritable(_:)`, D-113). Connection state and per-device reachability are independent
    /// of writability (D-36).
    public var isWritable: Bool {
        switch self {
        case .onOff, .brightness, .colorTemperature, .colorHSB, .lock, .targetPosition,
             .fanSpeed, .fanDirection, .oscillate, .fanMode,
             .targetTemperature, .thermostatMode, .heatingThreshold, .coolingThreshold, .targetHumidity,
             .humidifierThreshold, .dehumidifierThreshold, .humidifierMode,
             .position, .securitySystem:
            true
        case .temperature, .humidity, .motion, .contact, .occupancy, .currentPosition, .battery, .powerState,
             .airQuality, .co2, .lightLevel, .leak, .smoke, .button,
             .thermostatState, .humidifierState, .percentOpen, .positionState, .obstructionDetected,
             .carbonMonoxide, .carbonMonoxideLevel, .co2Detected, .tampered, .fault, .lowBattery, .inUse,
             .pm25, .pm10, .voc, .custom:
            false
        }
    }

    /// Type-checks `value` against `valueKind`: booleans/objects by JSON type, numbers by type and
    /// (when given) `min`/`max`, enumerations by string membership (every word, report-only ones included, so a
    /// reading of `jammed` validates; a write checks ``validateWrite(_:on:)``). `.event` and `.any` accept any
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

// MARK: - Settable subsets (ADR 0034 §5)

public extension Capability {
    /// The enumeration words a write may set, on any device: ``writableValues(on:)`` with no device type.
    var writableValues: [String]? {
        writableValues(on: nil)
    }

    /// The enumeration words a write may set on a device of `type` (`nil`: any device), in `valueKind` order;
    /// `nil` when the capability is not a writable enumeration. The one table of settable subsets (ADR 0034 §5):
    /// `lock` → `secured`, `unsecured` (`jammed`, `unknown` are report-only); `security_system` → `home`, `away`,
    /// `night`, `off` (`triggered` is report-only); `thermostat_mode` on a `heater_cooler` → `heat`, `cool`,
    /// `auto` (HAP 0xB2 has no `off`: that device turns off through `on_off`). Every other writable enumeration
    /// takes all its words.
    func writableValues(on type: DeviceType?) -> [String]? {
        guard isWritable, case let .enumeration(values) = valueKind else { return nil }
        let excluded: Set<String> = switch self {
        case .lock: ["jammed", "unknown"]
        case .securitySystem: ["triggered"]
        case .thermostatMode where type == .heaterCooler: ["off"]
        default: []
        }
        return values.filter { !excluded.contains($0) }
    }

    /// The enumeration words a device of `type` reports but a write cannot set (`jammed`, `unknown` for `lock`,
    /// `triggered` for `security_system`, `off` for a heater-cooler's `thermostat_mode`); empty for anything else.
    func reportOnlyValues(on type: DeviceType?) -> [String] {
        guard case let .enumeration(values) = valueKind, let writable = writableValues(on: type) else { return [] }
        return values.filter { !writable.contains($0) }
    }

    /// Whether `value` may be written to this capability on a device of `type` (`nil`: any device): writable,
    /// valid for its kind (``validate(_:)``), and, for an enumeration, one of ``writableValues(on:)``.
    func validateWrite(_ value: JSONValue, on type: DeviceType?) -> Bool {
        guard isWritable, validate(value) else { return false }
        guard let subset = writableValues(on: type) else { return true }
        return value.stringValue.map(subset.contains) ?? false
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
