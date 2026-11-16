// DeviceLabels and DeviceValueFormatter — display names and SF Symbols for capabilities and types (D-80), and
// values formatted by `valueKind` (D-44).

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

    /// The pill beside a capability the owner named in Sereno (D-132): a custom with an alias, or the standard
    /// capability a treated alias gives, so it is never mistaken for HomeKit's own.
    public static let customPill = "Custom"

    /// Whether `capability` carries the "Custom" pill on `device` (D-132): an alias stands behind it (ADR 0037).
    public static func isCustom(_ capability: Capability, on device: Device) -> Bool {
        device.alias(for: capability) != nil
    }

    /// Whether `capability` is shown on `device`'s page, its table cells and the pickers (D-132): not hidden by its
    /// alias, and not a custom whose treated alias already shows it under the standard capability (ADR 0037 §2, §3).
    public static func isShown(_ capability: Capability, on device: Device) -> Bool {
        guard !device.isHidden(capability) else { return false }
        return !capability.isVendor || device.treatedCapability(for: capability) == nil
    }

    /// "garage_door" becomes "Garage door"; a heater-cooler keeps its hyphen (ADR 0034 §4).
    public static func typeName(_ type: DeviceType) -> String {
        if type == .heaterCooler {
            return "Heater-cooler"
        }
        let words = type.rawValue.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private static let typeSymbols: [String: String] = [
        "light": "lightbulb", "sensor": "sensor", "outlet": "powerplug", "lock": "lock",
        "garage_door": "door.garage.closed", "thermostat": "thermometer.medium", "fan": "fan",
        "humidifier": "humidity", "doorbell": "bell", "button": "button.programmable",
        "window_covering": "blinds.horizontal.closed", "switch": "switch.2", "door": "door.left.hand.closed",
        "window": "window.vertical.closed",
        // ADR 0034 §4, D-113.
        "air_purifier": "air.purifier", "heater_cooler": "air.conditioner.horizontal", "valve": "spigot",
        "security_system": "shield.lefthalf.filled",
    ]

    /// SF Symbol for a device type: the detail header's icon tile and the glyph before a row's name (D-80).
    public static func symbol(for type: DeviceType) -> String {
        typeSymbols[type.rawValue] ?? "cube"
    }

    /// The reading glyph of a standard capability (D-80): one SF Symbol each, Battery by its level. `nil` for
    /// Color (drawn as a swatch) and for other characteristics (they read "Name value", D-83).
    public static func symbol(for capability: Capability, value: JSONValue? = nil) -> String? {
        capability == .battery ? batterySymbol(value?.doubleValue) : capabilitySymbols[capability.stringValue]
    }

    private static let capabilitySymbols: [String: String] = [
        "on_off": "power", "brightness": "sun.max", "color_temperature": "circle.lefthalf.filled",
        "temperature": "thermometer.medium", "humidity": "humidity", "motion": "figure.walk.motion",
        "contact": "door.left.hand.closed", "occupancy": "person", "lock": "lock",
        "target_position": "door.garage.closed", "current_position": "door.garage.open",
        "power_state": "powerplug", "air_quality": "aqi.medium", "co2": "carbon.dioxide.cloud",
        "light_level": "sun.horizon", "leak": "drop.triangle", "smoke": "smoke", "button": "button.programmable",
        // Capability set v2 (ADR 0034 §2).
        "fan_speed": "fan", "fan_direction": "arrow.clockwise", "oscillate": "fan.oscillation",
        "fan_mode": "fan.badge.automatic",
        "target_temperature": "dial.medium", "thermostat_mode": "thermometer.snowflake", "thermostat_state": "flame",
        "heating_threshold": "thermometer.high", "cooling_threshold": "thermometer.low",
        "target_humidity": "humidity.fill", "humidifier_threshold": "drop.degreesign",
        "dehumidifier_threshold": "drop.degreesign.slash", "humidifier_mode": "humidifier",
        "humidifier_state": "humidifier.and.droplets",
        "position": "blinds.horizontal.open", "percent_open": "percent", "position_state": "arrow.up.and.down",
        "obstruction_detected": "hand.raised",
        "security_system": "lock.shield", "carbon_monoxide": "carbon.monoxide.cloud.fill",
        "carbon_monoxide_level": "carbon.monoxide.cloud", "co2_detected": "carbon.dioxide.cloud.fill",
        "tampered": "exclamationmark.shield", "fault": "exclamationmark.triangle", "low_battery": "battery.25percent",
        "in_use": "drop",
        "pm2_5": "aqi.low", "pm10": "aqi.high", "voc": "allergens",
    ]

    /// "battery.0percent" … "battery.100percent" by the nearest quarter; an unknown level reads as empty.
    static func batterySymbol(_ level: Double?) -> String {
        let quarter = Int((max(0, min(100, level ?? 0)) / 25).rounded())
        return "battery.\(quarter * 25)percent"
    }
}

public enum DeviceValueFormatter {
    public static let placeholder = CapabilityValueFormatter.placeholder

    /// One value formatted by the capability's `valueKind`: "On", "72%", "21.3 °C", "Secured", "H 210 · S 80 · B 100"
    /// (D-44); see ``CapabilityValueFormatter/text(_:for:temperatureUnit:)`` in DeviceKit. Temperatures read in
    /// `temperatureUnit`, the Mac's unit unless a caller (a test) names one (D-111).
    public static func format(
        _ value: JSONValue,
        for capability: Capability,
        temperatureUnit: TemperatureUnit = CapabilityValueFormatter.displayTemperatureUnit
    ) -> String {
        CapabilityValueFormatter.text(value, for: capability, temperatureUnit: temperatureUnit)
    }

    /// One value on `device`: a custom capability the owner named reads as its alias writes it, the List label or the
    /// number with its unit ("42.6 W", "Light"; ADR 0037 §1, `CapabilityAlias.text`); anything else as
    /// ``format(_:for:temperatureUnit:)`` (a treated standard capability keeps the standard formatting).
    public static func format(
        _ value: JSONValue,
        for capability: Capability,
        on device: Device,
        temperatureUnit: TemperatureUnit = CapabilityValueFormatter.displayTemperatureUnit
    ) -> String {
        if capability.isVendor, let alias = device.capabilityAliases[capability] {
            return alias.text(value)
        }
        return format(value, for: capability, temperatureUnit: temperatureUnit)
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

    /// The Last seen cell (D-82): a reachable device's relative time ("5 min ago", "—" when never seen); an
    /// unreachable one reads "Unreachable · 2 d ago", or "Unreachable · 2 d" in the narrow layout.
    public static func lastSeen(of device: Device, now: Date, short: Bool = false) -> String {
        guard !device.reachable else { return relative(device.lastSeen, now: now) }
        guard device.lastSeen != nil else { return "Unreachable" }
        let time = relative(device.lastSeen, now: now)
        return "Unreachable · " + (short && time.hasSuffix(" ago") ? String(time.dropLast(" ago".count)) : time)
    }

    /// Up to one decimal, no trailing ".0".
    static func numberText(_ number: Double) -> String {
        CapabilityValueFormatter.numberText(number)
    }
}
