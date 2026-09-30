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

/// number → a numeric field with a unit suffix; invalid text shows an inline error and leaves the value alone.
public struct NumberFieldControl: View {
    @Binding private var value: Double?
    private let label: String
    private let unit: String?
    private let placeholder: String
    @State private var text: String

    public init(_ label: String, value: Binding<Double?>, unit: String? = nil, placeholder: String = "") {
        self.label = label
        _value = value
        self.unit = unit
        self.placeholder = placeholder
        _text = State(initialValue: value.wrappedValue.map(FieldValueCoding.numberText) ?? "")
    }

    private var parse: FieldValueCoding.NumberParse {
        FieldValueCoding.parseNumber(text)
    }

    private var message: FieldMessage? {
        parse == .invalid ? .error("Enter a number.") : nil
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                FieldTextInput(
                    text: $text, prompt: placeholder, accessibilityName: label, alignment: .trailing,
                    severity: message?.severity
                )
                .frame(width: 76)
                if let unit {
                    Text(unit)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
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

/// select → a popup button over `options`. A stored value that is not an option shows a warning.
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

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            PopupButton(
                selection: Binding<String?>(
                    get: { selection.isEmpty ? nil : selection },
                    set: { selection = $0 ?? "" }
                ),
                items: options.map { PopupItem($0.value, title: $0.label) },
                placeholder: placeholder,
                accessibilityLabel: label
            )
            if unknown {
                FieldMessageView(message: .warning("\u{201C}\(selection)\u{201D} is not an available option."))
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
                LabeledRow("Enabled") { SwitchControl("Enabled", isOn: $flag) }
                LabeledRow("Method") {
                    SelectControl("Method", options: ["GET", "POST"].map(FieldKind.Option.init), selection: $choice)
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
