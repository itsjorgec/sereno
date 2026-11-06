// DeviceConditionField — the controls of the Device Event trigger's "Fires when" group (D-92,
// `mockups/06-flow-device-config.html` `condition`): segments for on/off and two named states, a popup with "how
// often" beside each number choice otherwise, and the two number fields of "is between". The choices, the value
// input and the edits come from `DeviceConditionForm`; a trigger's value is never a template (mockup `condMap`
// note), so there is no `{{ }}` button here.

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

#Preview("Fires when") {
    struct Demo: View {
        @State private var motion = "equals true"
        @State private var humidity = "crosses_above"
        @State private var pair: JSONValue? = [40, 60]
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
