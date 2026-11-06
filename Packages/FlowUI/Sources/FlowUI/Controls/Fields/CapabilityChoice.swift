// CapabilityChoice — the config edits for choosing a capability or a device (D-89, D-92 hand-off), the one place
// this rule lives. Choosing a capability stores it, and on a Device Event trigger resets the condition when the
// stored one no longer fits the new capability ("It changes", value cleared). A condition that still fits is kept,
// and its value is kept when it still suits the condition's input. Choosing devices that do not offer the stored
// capability picks the first one they do, through the same rule. The fitting judgement is `DeviceConditionForm`'s.
// Each result is applied as one `EditorDocument.setConfig`, so one choice is one undo step. Pure, so `swift test`
// covers it.

import DeviceKit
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

    /// The edits for choosing the devices `ids` in the device `field`: the device keys and, when the chosen
    /// devices do not offer the stored capability, the first capability they do offer, with the condition rule of
    /// ``edits(choosing:in:type:capabilityNames:)``. While the Home has not loaded (or no chosen device is in it)
    /// nothing can be judged, so only the devices change.
    static func edits(
        choosingDevices ids: [String],
        field: FieldSchema,
        in config: [String: JSONValue],
        type: ActionType,
        devices: [Device]
    ) -> [String: JSONValue?] {
        var edits = InspectorFieldCoding.edits(forDevices: ids, field: field)
        let writableOnly = ActionSchemas.fields(for: type).first { $0.kind == .capability }?.writableOnly ?? false
        let offered = AnyDeviceChoice.capabilityOptions(selection: ids, devices: devices, writableOnly: writableOnly)
        let chosen = devices.filter { ids.contains($0.id.rawValue) }
        let resolved = !chosen.isEmpty || (AnyDeviceChoice.isAny(ids) && !devices.isEmpty)
        let current = config["capability"]?.stringValue ?? ""
        guard resolved, !offered.contains(where: { $0.stringValue == current }) else { return edits }
        let names = chosen.count == 1 ? chosen[0].capabilityNames : [:]
        let capability = Self.edits(
            choosing: offered.first?.stringValue ?? "", in: config, type: type, capabilityNames: names
        )
        edits.merge(capability) { own, _ in own }
        return edits
    }
}
