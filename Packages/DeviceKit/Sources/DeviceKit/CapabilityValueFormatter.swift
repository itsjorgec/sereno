// CapabilityValueFormatter — a capability value as people read it (D-44): "On", "72%", "21.3 °C", "Secured".
// Lives in DeviceKit so the Device Event payload (`value_text`), the Devices view and notifications agree.

import FlowEngine
import Foundation

/// Formats a capability value by the capability's value kind (D-44).
public enum CapabilityValueFormatter {
    /// The text for a missing or `null` value.
    public static let placeholder = "—"

    /// `value` as text for `capability`: booleans read by meaning ("On"/"Off", "Motion"/"Clear",
    /// "Occupied"/"Vacant", "Leak"/"Dry", "Smoke"/"Clear", else "Yes"/"No"); numbers rounded to one decimal
    /// with the unit ("72%", "21.3 °C", "2700 K"); enumerations and button events capitalised ("Secured");
    /// a colour as "H 210 · S 80 · B 100"; `null` as ``placeholder``. A value that does not fit the kind
    /// falls back to its plain text (strings as-is, containers as compact JSON).
    public static func text(_ value: JSONValue, for capability: Capability) -> String {
        if value.isNull {
            return placeholder
        }
        switch capability.valueKind {
        case .boolean:
            guard let flag = value.boolValue else { return plainText(of: value) }
            return booleanText(flag, capability)
        case let .number(unit, _, _):
            guard let number = value.doubleValue else { return plainText(of: value) }
            return numberText(number) + unitSuffix(unit)
        case .enumeration, .event:
            return capitalised(value.stringValue ?? plainText(of: value))
        case .object:
            guard let object = value.objectValue else { return plainText(of: value) }
            let parts = [("H", "h"), ("S", "s"), ("B", "b")].compactMap { label, key in
                object[key]?.doubleValue.map { "\(label) \(numberText($0))" }
            }
            return parts.isEmpty ? plainText(of: value) : parts.joined(separator: " · ")
        case .any:
            return plainText(of: value)
        }
    }

    /// A number rounded to one decimal, without a trailing `.0` (`72`, `21.3`).
    public static func numberText(_ number: Double) -> String {
        let rounded = (number * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(rounded)
    }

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
