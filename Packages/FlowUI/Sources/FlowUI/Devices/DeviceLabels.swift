// DeviceLabels and DeviceValueFormatter — display names for capabilities and types, and the "Last value" column
// (the most informative capability's value formatted by `valueKind`).

import DeviceKit
import FlowEngine
import Foundation

public enum DeviceLabels {
    /// The capability's name (D-43): ``Capability/displayName`` from DeviceKit, so the Devices view, the
    /// pickers and the Device Event payload agree.
    public static func name(of capability: Capability) -> String {
        capability.displayName
    }

    /// The capability's name on one device: HomeKit's own name for an unmapped characteristic when the accessory
    /// gives one (``Device/capabilityNames``, D-71), else ``name(of:)``.
    public static func name(of capability: Capability, on device: Device) -> String {
        device.displayName(of: capability)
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
    public static let placeholder = CapabilityValueFormatter.placeholder

    /// One value formatted by the capability's `valueKind`: "On", "72%", "21.3 °C", "Secured", "H 210 · S 80 · B 100"
    /// (D-44); see ``CapabilityValueFormatter/text(_:for:)`` in DeviceKit.
    public static func format(_ value: JSONValue, for capability: Capability) -> String {
        CapabilityValueFormatter.text(value, for: capability)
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

    /// Up to one decimal, no trailing ".0".
    static func numberText(_ number: Double) -> String {
        CapabilityValueFormatter.numberText(number)
    }
}
