// Text, number, switch, select and template-placeholder field controls (DESIGN §8 "Field kinds → controls").

import FlowEngine
import SwiftUI

/// text → a single-line text field.
public struct TextFieldControl: View {
    @Binding private var text: String
    private let label: String
    private let placeholder: String
    private let monospaced: Bool
    private let message: FieldMessage?

    public init(
        _ label: String, text: Binding<String>, placeholder: String = "", monospaced: Bool = false,
        message: FieldMessage? = nil
    ) {
        self.label = label
        _text = text
        self.placeholder = placeholder
        self.monospaced = monospaced
        self.message = message
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            FieldTextInput(
                text: $text, prompt: placeholder, accessibilityName: label, monospaced: monospaced,
                severity: message?.severity
            )
            if let message {
                FieldMessageView(message: message)
            }
        }
    }
}

/// number → a numeric field with a unit suffix; invalid text shows an inline error and leaves the value alone, a
/// number outside `range` is kept and warned about (the engine judges it, ADR 0027 §5).
public struct NumberFieldControl: View {
    @Binding private var value: Double?
    private let label: String
    private let unit: String?
    private let placeholder: String
    private let range: NumberRange?
    @State private var text: String

    public init(
        _ label: String, value: Binding<Double?>, unit: String? = nil, placeholder: String = "",
        range: NumberRange? = nil
    ) {
        self.label = label
        _value = value
        self.unit = unit
        self.placeholder = placeholder
        self.range = range
        _text = State(initialValue: value.wrappedValue.map(FieldValueCoding.numberText) ?? "")
    }

    private var parse: FieldValueCoding.NumberParse {
        FieldValueCoding.parseNumber(text)
    }

    private var message: FieldMessage? {
        NumberFieldControl.message(for: parse, range: range, unit: unit)
    }

    /// "Enter a number." for text that does not parse; the range warning for a number outside `range`.
    static func message(for parse: FieldValueCoding.NumberParse, range: NumberRange?, unit: String?) -> FieldMessage? {
        switch parse {
        case .invalid: .error("Enter a number.")
        case let .value(number): range?.problem(for: number, unit: unit).map(FieldMessage.warning)
        case .empty: nil
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                FieldTextInput(
                    text: $text, prompt: placeholder, accessibilityName: label, alignment: .trailing,
                    severity: message?.severity
                )
                .frame(width: DesignTokens.Metrics.ValueControls.numberFieldWidth)
                if let unit {
                    Text(unit)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityHidden(true)
                }
            }
            if let message {
                FieldMessageView(message: message)
            }
        }
        .onChange(of: text) {
            switch parse {
            case .empty: value = nil
            case let .value(number): if value != number {
                    value = number
                }
            case .invalid: break
            }
        }
        .onChange(of: value) {
            if case let .value(current) = parse, current == value {
                return
            }
            if parse == .empty, value == nil {
                return
            }
            if parse == .invalid, value == nil {
                return
            }
            text = value.map(FieldValueCoding.numberText) ?? ""
        }
    }
}

/// boolean → an accent switch.
public struct SwitchControl: View {
    @Binding private var isOn: Bool
    private let label: String

    public init(_ label: String, isOn: Binding<Bool>) {
        self.label = label
        _isOn = isOn
    }

    public var body: some View {
        AccentSwitch(label, isOn: $isOn)
    }
}

/// select → a popup button over the options' titles, with the selected option's raw value as secondary monospace
/// text when it differs from the title (D-47). A stored value that is not an option shows a warning.
public struct SelectControl: View {
    @Binding private var selection: String
    private let label: String
    private let options: [FieldKind.Option]
    private let placeholder: String

    public init(
        _ label: String,
        options: [FieldKind.Option],
        selection: Binding<String>,
        placeholder: String = "Choose…"
    ) {
        self.label = label
        self.options = options
        _selection = selection
        self.placeholder = placeholder
    }

    private var unknown: Bool {
        !selection.isEmpty && !options.contains { $0.value == selection }
    }

    private var secondary: String? {
        options.first { $0.value == selection }?.secondary
    }

    /// The popup rows: one per option, titled by name.
    static func popupItems(_ options: [FieldKind.Option]) -> [PopupItem<String>] {
        options.map { PopupItem($0.value, title: $0.title, detail: $0.secondary) }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                PopupButton(
                    selection: Binding<String?>(
                        get: { selection.isEmpty ? nil : selection },
                        set: { selection = $0 ?? "" }
                    ),
                    items: Self.popupItems(options),
                    placeholder: placeholder,
                    accessibilityLabel: label
                )
                if let secondary {
                    Text(secondary)
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("Stored as \(secondary)")
                }
            }
            if unknown {
                FieldMessageView(message: .warning(
                    "\u{201C}\(MiddleElision.chip(selection))\u{201D} is not one of the options."
                ))
            }
        }
    }
}

/// template → a plain monospace field until the template editor (task 6.5) is wired in.
public struct TemplateFieldPlaceholder: View {
    @Binding private var text: String
    private let label: String
    private let placeholder: String
    private let message: FieldMessage?

    public init(_ label: String, text: Binding<String>, placeholder: String = "", message: FieldMessage? = nil) {
        self.label = label
        _text = text
        self.placeholder = placeholder
        self.message = message
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            FieldTextInput(
                text: $text, prompt: placeholder, accessibilityName: label, monospaced: true,
                severity: message?.severity, axis: .vertical
            )
            if let message {
                FieldMessageView(message: message)
            }
        }
    }
}

#Preview("Basic fields") {
    struct Demo: View {
        @State private var text = "hello"
        @State private var number: Double? = 60
        @State private var flag = true
        @State private var choice = "GET"
        @State private var template = "{{ trigger.value }}"
        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                LabeledRow("Name") { TextFieldControl("Name", text: $text) }
                LabeledRow("Timeout") { NumberFieldControl("Timeout", value: $number, unit: "s") }
                LabeledRow("Brightness") {
                    NumberFieldControl(
                        "Brightness",
                        value: $number,
                        unit: "%",
                        range: NumberRange(minimum: 0, maximum: 50)
                    )
                }
                LabeledRow("Enabled") { SwitchControl("Enabled", isOn: $flag) }
                LabeledRow("Method") {
                    SelectControl("Method", options: ["GET", "POST"].map(FieldKind.Option.init), selection: $choice)
                }
                LabeledRow("Respond") {
                    SelectControl(
                        "Respond",
                        options: [FieldKind.Option(value: "202 immediately", title: "Right away")],
                        selection: .constant("202 immediately")
                    )
                }
                StackedRow("Body") { TemplateFieldPlaceholder("Body", text: $template) }
                LabeledRow("Bad") {
                    TextFieldControl("Bad", text: $text, message: .warning("Unknown slug."))
                }
            }
            .frame(width: 340)
        }
    }
    return ControlPreviewPair { Demo() }
}
