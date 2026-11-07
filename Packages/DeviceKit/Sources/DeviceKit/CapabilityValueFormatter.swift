// CapabilityValueFormatter — a capability value as people read it (D-44): "On", "72%", "21.3 °C", "Secured".
// Lives in DeviceKit so the Device Event payload (`value_text`), the Devices view and notifications agree.

import FlowEngine
import Foundation
import Synchronization

/// The unit a temperature is shown in (D-111). Temperatures are stored, templated, compared and written in °C
/// (HAP is °C); only their text converts.
public enum TemperatureUnit: String, Sendable, Hashable, CaseIterable {
    case celsius
    case fahrenheit

    /// The unit `locale` shows temperatures in (Fahrenheit for `en_US`, Celsius for `de_DE`; the Mac's own
    /// Temperature setting when `locale` is `.autoupdatingCurrent`). Kelvin locales read Celsius.
    public init(locale: Locale) {
        self = UnitTemperature(forLocale: locale) == .fahrenheit ? .fahrenheit : .celsius
    }

    /// "°C" or "°F".
    public var symbol: String {
        switch self {
        case .celsius: "°C"
        case .fahrenheit: "°F"
        }
    }

    /// A °C value in this unit.
    public func fromCelsius(_ celsius: Double) -> Double {
        switch self {
        case .celsius: celsius
        case .fahrenheit: celsius * 9 / 5 + 32
        }
    }

    /// A value in this unit back in °C (what a slider shown in °F writes).
    public func toCelsius(_ value: Double) -> Double {
        switch self {
        case .celsius: value
        case .fahrenheit: (value - 32) * 5 / 9
        }
    }
}

/// Formats a capability value by the capability's value kind (D-44).
public enum CapabilityValueFormatter {
    /// The text for a missing or `null` value.
    public static let placeholder = "—"

    private static let displayUnit = Mutex(TemperatureUnit.celsius)

    /// The unit ``text(_:for:)`` shows temperatures in when the caller names none (D-111). Celsius until the host
    /// sets it once at launch (`setDisplayTemperatureUnit(TemperatureUnit(locale: .autoupdatingCurrent))`), so
    /// tests never depend on the machine's locale; a test that needs Fahrenheit passes `temperatureUnit:` instead.
    public static var displayTemperatureUnit: TemperatureUnit {
        displayUnit.withLock { $0 }
    }

    /// Sets ``displayTemperatureUnit`` (the composition root, from the Mac's locale).
    public static func setDisplayTemperatureUnit(_ unit: TemperatureUnit) {
        displayUnit.withLock { $0 = unit }
    }

    /// Whether `capability` is a temperature (its value is °C): `temperature`, `target_temperature`,
    /// `heating_threshold`, `cooling_threshold`.
    public static func isTemperature(_ capability: Capability) -> Bool {
        if case .number(unit: "°C", _, _) = capability.valueKind {
            return true
        }
        return false
    }

    /// `value` as text for `capability`: booleans read by meaning ("On"/"Off", "Motion"/"Clear",
    /// "Obstructed"/"Clear", "Low"/"OK", else "Yes"/"No"); numbers rounded to one decimal with the unit ("72%",
    /// "21.3 °C", "2700 K", "12 µg/m³"), temperatures converted to `temperatureUnit` with its symbol ("70.3 °F",
    /// D-111); enumeration words and button events capitalised with spaces for underscores ("Secured",
    /// "Counterclockwise"); a colour as "H 210 · S 80 · B 100"; `null` as ``placeholder``. A value that does not
    /// fit the kind falls back to its plain text (strings as-is, containers as compact JSON).
    public static func text(
        _ value: JSONValue,
        for capability: Capability,
        temperatureUnit: TemperatureUnit = displayTemperatureUnit
    ) -> String {
        if value.isNull {
            return placeholder
        }
        switch capability.valueKind {
        case .boolean:
            guard let flag = value.boolValue else { return plainText(of: value) }
            return booleanText(flag, capability)
        case let .number(unit, _, _):
            guard let number = value.doubleValue else { return plainText(of: value) }
            return measurementText(number, unit: unit, temperature: isTemperature(capability) ? temperatureUnit : nil)
        case .enumeration:
            guard let word = value.stringValue else { return plainText(of: value) }
            return enumerationText(word)
        case .event:
            return capitalised(value.stringValue ?? plainText(of: value))
        case .object:
            return colorText(value)
        case .any:
            return plainText(of: value)
        }
    }

    /// An enumeration word as people read it: "secured" → "Secured", "counter_clockwise" → "Counterclockwise",
    /// any other underscore a space ("not_ready" → "Not ready").
    public static func enumerationText(_ word: String) -> String {
        if word == "counter_clockwise" {
            return "Counterclockwise"
        }
        return capitalised(word.replacingOccurrences(of: "_", with: " "))
    }

    /// A number rounded to one decimal, without a trailing `.0` (`72`, `21.3`).
    public static func numberText(_ number: Double) -> String {
        let rounded = (number * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(rounded)
    }

    /// A colour as "H 210 · S 80 · B 100"; anything without those keys as plain text.
    private static func colorText(_ value: JSONValue) -> String {
        guard let object = value.objectValue else { return plainText(of: value) }
        let parts = [("H", "h"), ("S", "s"), ("B", "b")].compactMap { label, key in
            object[key]?.doubleValue.map { "\(label) \(numberText($0))" }
        }
        return parts.isEmpty ? plainText(of: value) : parts.joined(separator: " · ")
    }

    /// A number with its unit; a temperature (`temperature` set) converted from °C with the unit's symbol.
    private static func measurementText(_ number: Double, unit: String?, temperature: TemperatureUnit?) -> String {
        guard let temperature else { return numberText(number) + unitSuffix(unit) }
        return numberText(temperature.fromCelsius(number)) + " " + temperature.symbol
    }

    /// Boolean words per capability (D-44, D-110): (true, false); any other boolean reads "Yes" / "No".
    private static let booleanWords: [Capability: (yes: String, no: String)] = [
        .onOff: ("On", "Off"),
        .oscillate: ("On", "Off"),
        .motion: ("Motion", "Clear"),
        .occupancy: ("Occupied", "Vacant"),
        .leak: ("Leak", "Dry"),
        .smoke: ("Smoke", "Clear"),
        .obstructionDetected: ("Obstructed", "Clear"),
        .carbonMonoxide: ("CO detected", "Clear"),
        .co2Detected: ("CO₂ detected", "Clear"),
        .tampered: ("Tampered", "OK"),
        .fault: ("Fault", "OK"),
        .lowBattery: ("Low", "OK"),
        .inUse: ("In use", "Not in use"),
    ]

    private static func booleanText(_ flag: Bool, _ capability: Capability) -> String {
        let words = booleanWords[capability] ?? ("Yes", "No")
        return flag ? words.yes : words.no
    }

    private static func unitSuffix(_ unit: String?) -> String {
        guard let unit else { return "" }
        return unit == "%" ? "%" : " " + unit
    }

    private static func plainText(of value: JSONValue) -> String {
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
