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
    /// capability → a popup filtered by the chosen device(s) (`CapabilityPickerControl`).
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

    /// One choice of a `.select` field: the stored `value` and the human `label`.
    public struct Option: Sendable, Hashable, Identifiable {
        public var value: String
        public var label: String
        public var id: String {
            value
        }

        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }

        /// An option whose label is its value.
        public init(_ value: String) {
            self.init(value: value, label: value)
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

    /// The label for a stored select `value`, or `nil` when the kind is not `.select` or has no such option.
    public func label(forValue value: String) -> String? {
        options.first { $0.value == value }?.label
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
        case .text, .number, .boolean, .select, .device, .capability, .flow, .credential, .duration: false
        }
    }
}
