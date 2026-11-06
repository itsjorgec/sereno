// DeviceConditionField — the controls of the Device Event trigger's "Fires when" group (D-92,
// `mockups/06-flow-device-config.html` `condition`): segments for on/off and two named states, a popup with "how
// often" beside each number choice otherwise, the two number fields of "is between", and the Threshold or Value
// number field with the `{{ }}` button of "Set to" (D-91), which swaps it for a template field and back (owner,
// 2026-11-05, replacing the mockup `condMap` note that a trigger's value is never a template). The choices, the
// value input, the edits and the swap rules come from `DeviceConditionForm`.

import FlowEngine
import SwiftUI

/// "Fires when": segments when the capability has two or three choices, a popup otherwise. A stored condition
/// that does not fit is listed (marked) and explained under the control, never rewritten.
struct DeviceConditionChoiceControl: View {
    let label: String
    let form: DeviceConditionForm
    /// The chosen ``DeviceConditionChoice/id``; writing one applies ``DeviceConditionForm/edits(choosing:)``.
    @Binding var selection: String

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if form.kind.usesSegments, form.selected.fits {
                SegmentedControl(
                    selection: $selection, options: form.choices.map(\.id), accessibilityLabel: label
                ) { id in
                    form.choices.first { $0.id == id }?.title ?? id
                }
            } else {
                PopupButton(
                    selection: Binding<String?>(get: { selection }, set: { selection = $0 ?? selection }),
                    items: form.choices.map { PopupItem($0.id, title: $0.title, detail: $0.detail) },
                    accessibilityLabel: label
                )
            }
            if let warning = form.warning {
                FieldMessageView(message: .warning(warning))
            }
        }
    }
}

/// "Range": two number fields, low "to" high, with the capability's unit after the second; stored as
/// `[low, high]` (`DeviceEventConfig` "between"). A side left empty is stored as `null` so the engine reports it.
struct NumberPairControl: View {
    let label: String
    let unit: String?
    let range: NumberRange?
    @Binding var value: JSONValue?

    /// Side `index` (0 low, 1 high) of a stored pair, `nil` when absent or not a number.
    nonisolated static func side(_ index: Int, of value: JSONValue?) -> Double? {
        value?.arrayValue.flatMap { $0.count == 2 ? $0[index].doubleValue : nil }
    }

    /// `value` with side `index` set to `number`; an empty side is `null`, both empty removes the value.
    nonisolated static func setting(_ index: Int, to number: Double?, in value: JSONValue?) -> JSONValue? {
        var pair = value?.arrayValue.flatMap { $0.count == 2 ? $0 : nil } ?? [.null, .null]
        pair[index] = number.map(JSONValue.number) ?? .null
        return pair.allSatisfy(\.isNull) ? nil : .array(pair)
    }

    private func side(_ index: Int) -> Binding<Double?> {
        Binding(
            get: { Self.side(index, of: value) },
            set: { value = Self.setting(index, to: $0, in: value) }
        )
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
            NumberFieldControl(label + ", from", value: side(0), placeholder: "40", range: range)
            Text("to")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
            NumberFieldControl(label + ", to", value: side(1), unit: unit, placeholder: "60", range: range)
        }
    }
}

/// Threshold or Value: a number field with the capability's unit, or, while `showsTemplate`, the template field
/// with what it must produce under it; the `{{ }}` button at the end of the row swaps them (``TemplateToggleButton``,
/// as on "Set to"). The row owns the swap (``DeviceConditionForm/leavingTemplate(current:remembered:)``) because
/// the template field takes the stacked label (D-48).
struct ThresholdValueField<TemplateContent: View>: View {
    let label: String
    let form: DeviceConditionForm
    let showsTemplate: Bool
    @Binding var number: Double?
    var placeholder = ""
    let toggle: () -> Void
    @ViewBuilder var template: () -> TemplateContent

    var body: some View {
        if showsTemplate {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.sp2) {
                    template()
                    TemplateToggleButton(isOn: true, action: toggle)
                }
                Text(form.templateLine)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                NumberFieldControl(
                    label, value: $number, unit: form.kind.unit, placeholder: placeholder, range: form.kind.range
                )
                Spacer(minLength: 0)
                TemplateToggleButton(isOn: false, action: toggle)
            }
        }
    }
}

#Preview("Fires when") {
    struct Demo: View {
        @State private var motion = "equals true"
        @State private var humidity = "crosses_above"
        @State private var pair: JSONValue? = [40, 60]
        @State private var threshold: Double? = 60
        @State private var templated = "{{ 50 + 10 }}"
        @State private var showsTemplate = false
        func toggle() {
            showsTemplate.toggle()
        }

        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                LabeledRow("Fires when") {
                    DeviceConditionChoiceControl(
                        label: "Fires when",
                        form: DeviceConditionForm(config: [
                            "capability": "motion", "condition": "equals", "value": true,
                        ]),
                        selection: $motion
                    )
                }
                LabeledRow("Fires when") {
                    DeviceConditionChoiceControl(
                        label: "Fires when",
                        form: DeviceConditionForm(config: ["capability": "humidity", "condition": "crosses_above"]),
                        selection: $humidity
                    )
                }
                LabeledRow("Range") {
                    NumberPairControl(
                        label: "Range",
                        unit: "%",
                        range: NumberRange(minimum: 0, maximum: 100),
                        value: $pair
                    )
                }
                LabeledRow("Threshold") {
                    ThresholdValueField(
                        label: "Threshold",
                        form: DeviceConditionForm(config: ["capability": "humidity", "condition": "crosses_above"]),
                        showsTemplate: showsTemplate, number: $threshold, placeholder: "60",
                        toggle: toggle
                    ) {
                        TemplateFieldPlaceholder("Threshold", text: $templated)
                    }
                }
                LabeledRow("Fires when") {
                    DeviceConditionChoiceControl(
                        label: "Fires when",
                        form: DeviceConditionForm(config: [
                            "capability": "motion", "condition": "greater_than", "value": 3,
                        ]),
                        selection: .constant("greater_than")
                    )
                }
            }
            .frame(width: 340)
        }
    }
    return ControlPreviewPair { Demo() }
}
