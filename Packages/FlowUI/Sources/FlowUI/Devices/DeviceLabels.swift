// DeviceLabels and DeviceValueFormatter — display names for capabilities and types, and the "Last value" column
// (the most informative capability's value formatted by `valueKind`).

import DeviceKit
import FlowEngine
import Foundation

public enum DeviceLabels {
    private static let capabilityNames: [String: String] = [
        "on_off": "On / off", "brightness": "Brightness", "color_temperature": "Color temperature",
        "color_hsb": "Color", "temperature": "Temperature", "humidity": "Humidity", "motion": "Motion",
        "contact": "Contact", "occupancy": "Occupancy", "lock": "Lock", "target_position": "Target position",
        "current_position": "Current position", "battery": "Battery", "power_state": "Power state",
        "air_quality": "Air quality", "co2": "CO₂", "light_level": "Light level", "leak": "Leak",
        "smoke": "Smoke", "button": "Button",
    ]

    public static func name(of capability: Capability) -> String {
        if case let .custom(id) = capability {
            return id
        }
        return capabilityNames[capability.stringValue] ?? capability.stringValue
    }

    /// "garage_door" becomes "Garage door".
    public static func typeName(_ type: DeviceType) -> String {
        let words = type.rawValue.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private static let typeSymbols: [String: String] = [
        "light": "lightbulb", "sensor": "sensor", "outlet": "powerplug", "lock": "lock",
        "garage_door": "door.garage.closed", "thermostat": "thermometer.medium", "fan": "fan",
        "humidifier": "humidity", "doorbell": "bell", "button": "button.programmable",
        "window_covering": "blinds.horizontal.closed",
    ]

    /// SF Symbol for the detail header's icon tile.
    public static func symbol(for type: DeviceType) -> String {
        typeSymbols[type.rawValue] ?? "cube"
    }
}

public enum DeviceValueFormatter {
    public static let placeholder = "—"

    /// One value formatted by the capability's `valueKind`: "On", "72%", "21.3 °C", "Secured", "H 210 · S 80 · B 100".
    public static func format(_ value: JSONValue, for capability: Capability) -> String {
        if value.isNull {
            return placeholder
        }
        switch capability.valueKind {
        case .boolean:
            guard let flag = value.boolValue else { return text(of: value) }
            return booleanText(flag, capability)
        case let .number(unit, _, _):
            guard let number = value.doubleValue else { return text(of: value) }
            return numberText(number) + unitSuffix(unit)
        case .enumeration:
            return capitalised(value.stringValue ?? text(of: value))
        case .object:
            guard let object = value.objectValue else { return text(of: value) }
            let parts = [("H", "h"), ("S", "s"), ("B", "b")].compactMap { label, key in
                object[key]?.doubleValue.map { "\(label) \(numberText($0))" }
            }
            return parts.isEmpty ? text(of: value) : parts.joined(separator: " · ")
        case .event:
            return capitalised(value.stringValue ?? text(of: value))
        case .any:
            return text(of: value)
        }
    }

    /// The Last value cell: lights read "On · 72%"; otherwise the first present capability in `priority`.
    public static func summary(of device: Device) -> String {
        guard !device.state.isEmpty else { return placeholder }
        if let on = device.value(of: .onOff), !on.isNull {
            var text = format(on, for: .onOff)
            if on.boolValue == true, let level = device.value(of: .brightness), !level.isNull {
                text += " · " + format(level, for: .brightness)
            }
            return text
        }
        for capability in priority {
            if let value = device.value(of: capability), !value.isNull {
                return format(value, for: capability)
            }
        }
        for capability in device.capabilities {
            if let value = device.value(of: capability), !value.isNull {
                return format(value, for: capability)
            }
        }
        return placeholder
    }

    /// "5 min ago"; `nil` is "—".
    public static func relative(_ date: Date?, now: Date) -> String {
        guard let date else { return placeholder }
        let seconds = Int(now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default: return "\(seconds / 86400) d ago"
        }
    }

    static let priority: [Capability] = [
        .lock, .targetPosition, .currentPosition, .temperature, .humidity, .motion, .contact, .occupancy,
        .leak, .smoke, .co2, .airQuality, .lightLevel, .powerState, .brightness, .colorHSB, .colorTemperature,
        .battery, .button,
    ]

    private static func booleanText(_ flag: Bool, _ capability: Capability) -> String {
        switch capability {
        case .onOff: flag ? "On" : "Off"
        case .motion: flag ? "Motion" : "Clear"
        case .occupancy: flag ? "Occupied" : "Vacant"
        case .leak: flag ? "Leak" : "Dry"
        case .smoke: flag ? "Smoke" : "Clear"
        default: flag ? "Yes" : "No"
        }
    }

    private static func unitSuffix(_ unit: String?) -> String {
        guard let unit else { return "" }
        return unit == "%" ? "%" : " " + unit
    }

    /// Up to one decimal, no trailing ".0".
    static func numberText(_ number: Double) -> String {
        let rounded = (number * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(rounded)
    }

    private static func text(of value: JSONValue) -> String {
        switch value {
        case let .string(string): string
        case let .number(number): numberText(number)
        case let .bool(flag): flag ? "true" : "false"
        case .null: placeholder
        case .array, .object: (try? String(data: JSONEncoder().encode(value), encoding: .utf8)) ?? placeholder
        }
    }

    private static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}
