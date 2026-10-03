// CapabilityValueField — the Device Action `value` control chosen by the selected capability's `valueKind` (D-47,
// task 7b.4): boolean → switch, number → number field with unit and range, enumeration → popup of names, object
// (HSB) → H/S/B number fields, event/any → text. A `{{ }}` value or an unknown capability falls back to the
// template editor; "Use a template" / "Use a value" switch between them. The JSON written is what
// `DeviceActionConfig.value` and the executor expect (a bool, a number, a string or `{ h, s, b }`).

import DeviceKit
import FlowEngine
import SwiftUI

/// The pure part of ``CapabilityValueField``: which editor a value gets and what each editor writes. UIKit-free.
public enum CapabilityValueModel {
    /// The control the value is edited with.
    public enum Editor: Sendable, Hashable {
        /// An accent switch; `on` / `off` are the capability's words ("On" / "Off").
        case toggle(on: String, off: String)
        /// A number field with the capability's unit and range.
        case number(unit: String?, range: NumberRange?)
        /// A popup over the allowed values, titled by name.
        case choice([FieldKind.Option])
        /// Hue, saturation and brightness fields (`{ "h", "s", "b" }`).
        case color
        /// A typed-literal text field (events and vendor characteristics).
        case text
        /// The template editor.
        case template
    }

    /// The H/S/B components and their ranges.
    public static let hueRange = NumberRange(minimum: 0, maximum: 360)
    public static let percentRange = NumberRange(minimum: 0, maximum: 100)

    /// The capability of a config's `capability` string, `nil` when absent or unknown.
    public static func capability(in config: [String: JSONValue]) -> Capability? {
        config["capability"]?.stringValue.flatMap(Capability.init(string:))
    }

    /// Whether `value` is a `{{ … }}` template string.
    public static func isTemplate(_ value: JSONValue?) -> Bool {
        value?.stringValue.map(Template.containsExpression) ?? false
    }

    /// The editor for `value` of `capability`: the template editor when the value is a template, the capability is
    /// unknown or `prefersTemplate` (the user chose "Use a template"); otherwise by `valueKind`.
    public static func editor(for capability: Capability?, value: JSONValue?, prefersTemplate: Bool = false) -> Editor {
        guard let capability, !prefersTemplate, !isTemplate(value) else { return .template }
        return valueEditor(for: capability)
    }

    /// The value control of `capability`, ignoring the current value.
    public static func valueEditor(for capability: Capability) -> Editor {
        switch capability.valueKind {
        case .boolean:
            .toggle(
                on: DeviceValueFormatter.format(.bool(true), for: capability),
                off: DeviceValueFormatter.format(.bool(false), for: capability)
            )
        case let .number(unit, min, max):
            .number(unit: unit, range: range(for: capability, min: min, max: max))
        case let .enumeration(values):
            .choice(writableValues(of: capability, values).map { value in
                FieldKind.Option(value: value, title: DeviceValueFormatter.format(.string(value), for: capability))
            })
        case .object:
            .color
        case .event, .any:
            .text
        }
    }

    /// The range shown and checked: the `valueKind` bounds, at least 0 for percentages and Kelvin.
    static func range(for capability: Capability, min: Double?, max: Double?) -> NumberRange? {
        if min != nil || max != nil {
            return NumberRange(minimum: min, maximum: max)
        }
        if case .colorTemperature = capability {
            return NumberRange(minimum: 0)
        }
        return nil
    }

    /// Lock writes `secured` / `unsecured` only; `jammed` and `unknown` are states, not commands (as the Devices
    /// panel, D-31).
    static func writableValues(of capability: Capability, _ values: [String]) -> [String] {
        capability == .lock ? values.filter { $0 == "secured" || $0 == "unsecured" } : values
    }

    /// Whether "Use a value" is offered: only when the capability is known.
    public static func offersValueControl(for capability: Capability?) -> Bool {
        capability != nil
    }

    /// The value written when the user leaves the template editor for `editor`: on, the low end of the range, the
    /// first option, white; `nil` (remove the key) for a number without a range and for text.
    public static func startingValue(for editor: Editor) -> JSONValue? {
        switch editor {
        case .toggle: .bool(true)
        case let .number(_, range): range?.minimum.map(JSONValue.number)
        case let .choice(options): options.first.map { .string($0.value) }
        case .color: color(hue: 0, saturation: 0, brightness: 100)
        case .text, .template: nil
        }
    }

    /// The line under the row for `editor`: the range with its unit, the HSB ranges, or what a template accepts.
    public static func help(for editor: Editor) -> String? {
        switch editor {
        case let .number(unit, range): range?.text(unit: unit).map { $0 + "." }
        case .color: "Hue 0–360°, saturation and brightness 0–100%."
        case .text: "A value such as true, 50 or \"pressed\"."
        case .template: "A {{ reference }}, or a value such as true, 50 or \"open\"."
        case .toggle, .choice: nil
        }
    }

    // MARK: - Coding

    /// The switch state of `value` (`false` unless `true`).
    public static func bool(_ value: JSONValue?) -> Bool {
        value?.boolValue ?? false
    }

    /// The number of `value`, `nil` when it is not a number.
    public static func number(_ value: JSONValue?) -> Double? {
        value?.doubleValue
    }

    /// The selected option of `value`, `""` when it is not a string.
    public static func choice(_ value: JSONValue?) -> String {
        value?.stringValue ?? ""
    }

    /// One of the three colour fields.
    public struct Component: Sendable, Hashable, Identifiable {
        /// The member of `{ h, s, b }`.
        public var key: String
        /// The one-letter caption above the field.
        public var short: String
        public var name: String
        public var unit: String
        public var range: NumberRange
        /// The value assumed when the member is missing.
        public var fallback: Double
        public var id: String {
            key
        }
    }

    /// Hue, saturation, brightness, in that order.
    public static let components: [Component] = [
        Component(key: "h", short: "H", name: "hue", unit: "°", range: hueRange, fallback: 0),
        Component(key: "s", short: "S", name: "saturation", unit: "%", range: percentRange, fallback: 0),
        Component(key: "b", short: "B", name: "brightness", unit: "%", range: percentRange, fallback: 100),
    ]

    /// The member `key` of a colour `value`, `nil` when missing.
    public static func component(_ key: String, of value: JSONValue?) -> Double? {
        value?.objectValue?[key]?.doubleValue
    }

    /// `{ "h", "s", "b" }`, the shape `color_hsb` writes (DESIGN §10 Devices panel).
    public static func color(hue: Double, saturation: Double, brightness: Double) -> JSONValue {
        .object(["h": .number(hue), "s": .number(saturation), "b": .number(brightness)])
    }

    /// `value` with one component replaced (`key` is `h`, `s` or `b`); the others default to 0, 0, 100.
    public static func replacing(_ key: String, with number: Double?, in value: JSONValue?) -> JSONValue {
        var members = value?.objectValue ?? [:]
        for component in components where members[component.key] == nil {
            members[component.key] = .number(component.fallback)
        }
        members[key] = number.map(JSONValue.number) ?? .number(0)
        return .object(members)
    }
}

/// The Device Action value control (see ``CapabilityValueModel``). `template` renders the template editor for the
/// fallback; its text is the value's literal text and writes a typed literal (D-17).
struct CapabilityValueField<TemplateContent: View>: View {
    let label: String
    let capability: Capability?
    @Binding var value: JSONValue?
    @ViewBuilder var template: () -> TemplateContent
    @State private var prefersTemplate = false

    private var editor: CapabilityValueModel.Editor {
        CapabilityValueModel.editor(for: capability, value: value, prefersTemplate: prefersTemplate)
    }

    var body: some View {
        let editor = editor
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            control(editor)
            switchButton(editor)
        }
        // A template stays in the template editor while it is edited into a literal, until "Use a value".
        .onAppear { prefersTemplate = CapabilityValueModel.isTemplate(value) }
    }

    @ViewBuilder
    private func control(_ editor: CapabilityValueModel.Editor) -> some View {
        switch editor {
        case let .toggle(on, off):
            HStack(spacing: DesignTokens.Spacing.sp2) {
                SwitchControl(label, isOn: Binding(
                    get: { CapabilityValueModel.bool(value) },
                    set: { value = .bool($0) }
                ))
                Text(CapabilityValueModel.bool(value) ? on : off)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
            }
        case let .number(unit, range):
            NumberFieldControl(
                label,
                value: Binding(get: { CapabilityValueModel.number(value) }, set: { value = $0.map(JSONValue.number) }),
                unit: unit, range: range
            )
        case let .choice(options):
            SelectControl(label, options: options, selection: Binding(
                get: { CapabilityValueModel.choice(value) },
                set: { value = $0.isEmpty ? nil : .string($0) }
            ))
        case .color:
            colorFields
        case .text:
            TextFieldControl(
                label,
                text: Binding(
                    get: { InspectorFieldCoding.literalText(value) },
                    set: { value = $0.isEmpty ? nil : InspectorFieldCoding.typedValue($0) }
                ),
                placeholder: "pressed", monospaced: true
            )
        case .template:
            template()
        }
    }

    private var colorFields: some View {
        func part(_ key: String, _ fallback: Double) -> Double {
            CapabilityValueModel.component(key, of: value) ?? fallback
        }
        return HStack(alignment: .top, spacing: DesignTokens.Spacing.sp2) {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .fill(Color(hue: part("h", 0) / 360, saturation: part("s", 0) / 100, brightness: part("b", 100) / 100))
                .frame(width: 24, height: 24)
                .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
                .accessibilityHidden(true)
            ForEach(CapabilityValueModel.components) { component in
                VStack(alignment: .leading, spacing: 0) {
                    Text(component.short)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityHidden(true)
                    NumberFieldControl(
                        "\(label) \(component.name)",
                        value: Binding(
                            get: { CapabilityValueModel.component(component.key, of: value) },
                            set: { value = CapabilityValueModel.replacing(component.key, with: $0, in: value) }
                        ),
                        unit: component.unit, range: component.range
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func switchButton(_ editor: CapabilityValueModel.Editor) -> some View {
        if editor == .template {
            if CapabilityValueModel.offersValueControl(for: capability), let capability {
                TextButton("Use a value") {
                    prefersTemplate = false
                    if CapabilityValueModel.isTemplate(value) || !capability.validate(value ?? .null) {
                        value = CapabilityValueModel
                            .startingValue(for: CapabilityValueModel.valueEditor(for: capability))
                    }
                }
            }
        } else {
            TextButton("Use a template") { prefersTemplate = true }
        }
    }
}

#Preview("Capability value") {
    struct Demo: View {
        @State private var power: JSONValue? = true
        @State private var level: JSONValue? = 72
        @State private var lock: JSONValue? = "secured"
        @State private var color: JSONValue? = ["h": 210, "s": 80, "b": 100]
        @State private var templated: JSONValue? = "{{ trigger.value }}"
        @State private var text = "{{ trigger.value }}"
        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                row("On / off", .onOff, $power)
                row("Brightness", .brightness, $level)
                row("Lock", .lock, $lock)
                row("Color", .colorHSB, $color)
                row("Templated", .brightness, $templated)
            }
            .frame(width: 360)
        }

        func row(_ label: String, _ capability: Capability, _ value: Binding<JSONValue?>) -> some View {
            LabeledRow(label) {
                CapabilityValueField(label: label, capability: capability, value: value) {
                    TemplateFieldPlaceholder(label, text: $text)
                }
            }
        }
    }
    return ControlPreviewPair { Demo() }
}
