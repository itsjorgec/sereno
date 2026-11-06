// FieldKind — the vocabulary the inspector (task 6.7) maps config-schema fields to (DESIGN §8 "Field kinds →
// controls"). UIKit-free so `swift test` covers option lookups on macOS.

import Foundation

/// The kind of one inspector field. Each case names the DESIGN §8 control it renders as.
public enum FieldKind: Sendable, Hashable {
    /// text → a single-line text field (`TextFieldControl`).
    case text
    /// template → the template editor with `{{ … }}` pills (task 6.5; `TemplateFieldPlaceholder` until wired).
    case template
    /// number → a numeric field with an optional unit suffix (`NumberFieldControl`).
    case number(unit: String?)
    /// boolean → an accent switch (`SwitchControl`).
    case boolean
    /// select → a popup button over `options` (`SelectControl`).
    case select([Option])
    /// json → the structured key/value editor with a "Raw JSON" escape hatch (another task; stacked row, D-15).
    case json
    /// device → a searchable picker grouped by room that shows reachability (`DevicePickerControl`).
    case device
    /// capability → a list of the chosen device(s)' capabilities with live values, the "Now" line under it
    /// (`CapabilityPickerControl`, D-89, D-90).
    case capability
    /// flow → a picker over Flows (`FlowPickerControl`).
    case flow
    /// credential → a popup over credential names plus "New credential…" (`CredentialPickerControl`).
    case credential
    /// list → chips with add/remove (`ChipsControl`).
    case list
    /// rules → rule rows with `match` all/any (another task; stacked row, D-15).
    case rules
    /// duration → a text field accepting `30s`, `5m`, `2h` or seconds, validated inline (`DurationControl`).
    case duration
    /// capabilityValue → a value control chosen by the selected capability's `valueKind` (switch, number with
    /// unit, popup, H/S/B fields, text), falling back to the template editor (`CapabilityValueField`, D-47).
    case capabilityValue

    /// One choice of a `.select` field: the stored `value` and the human `title` shown in the popup (D-47: names
    /// first, the raw value as secondary text).
    public struct Option: Sendable, Hashable, Identifiable {
        /// The value written to the config (`greater_than`, `202 immediately`).
        public var value: String
        /// The name shown to the user ("Is greater than", "Right away").
        public var title: String
        public var id: String {
            value
        }

        public init(value: String, title: String) {
            self.value = value
            self.title = title
        }

        /// An option whose title is its value (`GET`, `Mon`).
        public init(_ value: String) {
            self.init(value: value, title: value)
        }

        /// The raw value shown next to the title, `nil` when it would only repeat it (`starts_with` beside
        /// "starts with", `default` beside "Default").
        public var secondary: String? {
            Self.normalized(value) == Self.normalized(title) ? nil : value
        }

        private static func normalized(_ text: String) -> String {
            text.replacingOccurrences(of: "_", with: " ").lowercased()
        }
    }

    /// The options of a `.select` field, empty for every other kind.
    public var options: [Option] {
        if case let .select(options) = self {
            options
        } else {
            []
        }
    }

    /// The title for a stored select `value`, or `nil` when the kind is not `.select` or has no such option.
    public func title(forValue value: String) -> String? {
        options.first { $0.value == value }?.title
    }

    /// Whether `value` is one of this select's options.
    public func hasOption(value: String) -> Bool {
        options.contains { $0.value == value }
    }

    /// The unit suffix of a `.number` field.
    public var unit: String? {
        if case let .number(unit) = self {
            unit
        } else {
            nil
        }
    }

    /// Whether the field's label stacks above its control (D-15: JSON, rules, list chips and multi-line
    /// templates need the full width) instead of sitting in the 96 pt label column.
    public var prefersStackedRow: Bool {
        switch self {
        case .json, .rules, .list, .template: true
        case .text, .number, .boolean, .select, .device, .capability, .flow, .credential, .duration,
             .capabilityValue: false
        }
    }
}

/// The accepted range of a number field (from the typed config or the capability's `valueKind`); either bound may
/// be open. UIKit-free.
public struct NumberRange: Sendable, Hashable {
    public var minimum: Double?
    public var maximum: Double?

    public init(minimum: Double? = nil, maximum: Double? = nil) {
        self.minimum = minimum
        self.maximum = maximum
    }

    /// A range with only a lower bound (`debounce_ms` ≥ 0).
    public static func atLeast(_ minimum: Double) -> NumberRange {
        NumberRange(minimum: minimum)
    }

    /// Whether `number` lies within the bounds.
    public func contains(_ number: Double) -> Bool {
        (minimum.map { number >= $0 } ?? true) && (maximum.map { number <= $0 } ?? true)
    }

    /// The range as words with the unit: "From 0 to 100%", "0 ms or more"; `nil` when unbounded.
    public func text(unit: String?) -> String? {
        switch (minimum, maximum) {
        case let (low?, high?): "From \(Self.number(low)) to \(Self.number(high))\(Self.suffix(unit))"
        case let (low?, nil): "\(Self.number(low))\(Self.suffix(unit)) or more"
        case let (nil, high?): "Up to \(Self.number(high))\(Self.suffix(unit))"
        case (nil, nil): nil
        }
    }

    /// The warning for a number outside the range ("Enter a number from 0 to 100%."), `nil` when it fits.
    public func problem(for number: Double, unit: String? = nil) -> String? {
        guard !contains(number) else { return nil }
        let suffix = Self.suffix(unit)
        switch (minimum, maximum) {
        case let (low?, high?): return "Enter a number from \(Self.number(low)) to \(Self.number(high))\(suffix)."
        case let (low?, nil): return "Enter a number of at least \(Self.number(low))\(suffix)."
        case let (nil, high?): return "Enter a number of at most \(Self.number(high))\(suffix)."
        case (nil, nil): return nil
        }
    }

    /// `"%"` attaches; any other unit is separated by a space.
    static func suffix(_ unit: String?) -> String {
        guard let unit, !unit.isEmpty else { return "" }
        return unit == "%" || unit == "°" ? unit : " " + unit
    }

    static func number(_ value: Double) -> String {
        FieldValueCoding.numberText(value)
    }
}
