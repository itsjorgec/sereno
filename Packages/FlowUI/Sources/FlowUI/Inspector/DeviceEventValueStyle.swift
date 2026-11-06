// DeviceEventValueStyle — whether the Device Event trigger's Range is a text field or its two number fields,
// decided when the row appears and again when the step, the capability or the condition changes, never on a
// keystroke (D-92). A Flow from before the number fields may hold a template or typed text there; the row then stays
// a text field while the owner types, even once the text reads as a pair ("40 to 60"), so the field is not swapped
// for another under the cursor. Threshold and Value do not need it: their `{{ }}` button keeps the template field
// until it is pressed (`InspectorFieldRow`, ``DeviceConditionForm/showsTemplate(_:prefersTemplate:)``). Pure, so
// `swift test` covers it.

import FlowEngine

struct DeviceEventValueStyle: Sendable, Hashable {
    /// What the decision is kept for: one step, one capability, one condition.
    struct Anchor: Sendable, Hashable {
        var action: ActionID
        var capability: String?
        var condition: String?
    }

    var anchor: Anchor
    /// The value row is a text field.
    var asText: Bool

    /// The style for `config` of `action`: the one `remembered` while its anchor holds, turning to text (never
    /// back) when the stored value is something only text can show; decided afresh when the anchor changes.
    static func current(
        remembered: DeviceEventValueStyle?, action: ActionID, config: [String: JSONValue]
    ) -> DeviceEventValueStyle {
        let anchor = Anchor(
            action: action, capability: config["capability"]?.stringValue,
            condition: config["condition"]?.stringValue
        )
        let needs = needsText(config)
        guard let remembered, remembered.anchor == anchor else {
            return DeviceEventValueStyle(anchor: anchor, asText: needs)
        }
        return DeviceEventValueStyle(anchor: anchor, asText: remembered.asText || needs)
    }

    /// Whether the stored value needs the text field: a Range that is not a pair of numbers.
    static func needsText(_ config: [String: JSONValue]) -> Bool {
        needsText(DeviceConditionForm(config: config))
    }

    static func needsText(_ form: DeviceConditionForm) -> Bool {
        switch form.valueInput {
        case .range: !InspectorFieldCoding.isNumberPair(form.value)
        case .none, .text, .threshold, .exactly: false
        }
    }
}
