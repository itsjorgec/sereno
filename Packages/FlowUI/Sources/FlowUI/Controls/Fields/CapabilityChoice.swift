// CapabilityChoice — the config edits for choosing a capability (D-89, D-92 hand-off): the capability itself, and on a
// Device Event trigger the condition reset when the stored one no longer fits the new capability ("It changes", value
// cleared). A condition that still fits is kept, and its value is kept when it still suits the condition's input. The
// fitting judgement is `DeviceConditionForm`'s. Pure, so `swift test` covers it.

import FlowEngine
import Foundation

enum CapabilityChoice {
    /// The edits that store `capability` (empty clears it) on an action of `type` whose config is `config`.
    static func edits(
        choosing capability: String,
        in config: [String: JSONValue],
        type: ActionType,
        capabilityNames: [String: String] = [:]
    ) -> [String: JSONValue?] {
        var edits: [String: JSONValue?] = [
            "capability": capability.isEmpty ? InspectorFieldCoding.removal : .string(capability),
        ]
        guard type == .deviceEvent, !capability.isEmpty,
              config["capability"]?.stringValue != capability
        else { return edits }
        var next = config
        next["capability"] = .string(capability)
        let form = DeviceConditionForm(config: next, capabilityNames: capabilityNames)
        if !form.selected.fits {
            edits["condition"] = .string(DeviceEventConfig.Condition.changed.rawValue)
            edits["value"] = .some(InspectorFieldCoding.removal)
            return edits
        }
        // A folded choice ("It becomes Secured") carries its value; any other keeps the value only if it suits.
        if form.selected.value == nil, let condition = form.condition,
           !DeviceConditionForm.keeps(form.value, for: DeviceConditionForm.input(for: condition, kind: form.kind))
        {
            edits["value"] = .some(InspectorFieldCoding.removal)
        }
        return edits
    }
}
