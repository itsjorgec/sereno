// CapabilityChoice — the config edits for choosing a capability or a device (D-89, D-91, D-92 hand-off), the one
// place this rule lives. Choosing a capability stores it, and on a Device Event trigger resets the condition when the
// stored one no longer fits the new capability ("It changes", value cleared). A condition that still fits is kept,
// and its value is kept when it still suits the condition's input. On a Device Action a literal "Set to" value the
// new capability does not accept is removed, so the engine's "Set to is required." shows; a template is kept.
// Choosing devices that do not offer the stored capability picks the first one the capability list shows, through
// the same rule; devices that share nothing keep the stored capability, so its field warns and unticking restores
// the step. Switching a Device Action between Set state and Get state (ADR 0033 §5) removes what the new mode cannot
// use: to Get state `value`, `verify` and `transition_ms`; to Set state "Any device" and a capability that cannot be
// set (re-picked from the devices' Controls when there are some). A Device Action judges "Set to" for the chosen
// devices' type when they share one (`sharedType`), so a heater-cooler drops a stored Off (ADR 0034 §5), and never
// re-picks a Control a chosen device marks read-only (D-113). The fitting judgements are `DeviceConditionForm`'s
// and `CapabilityValueModel`'s. Each result is applied
// as one `EditorDocument.setConfig`, so one choice is one undo step. Pure, so `swift test` covers it.

import DeviceKit
import FlowEngine
import Foundation

enum CapabilityChoice {
    /// The edits that store `capability` (empty clears it) on an action of `type` whose config is `config`;
    /// `deviceType` is the chosen devices' shared type (``sharedType(of:)``), for the words "Set to" accepts.
    static func edits(
        choosing capability: String,
        in config: [String: JSONValue],
        type: ActionType,
        capabilityNames: [String: String] = [:],
        deviceType: DeviceType? = nil
    ) -> [String: JSONValue?] {
        var edits: [String: JSONValue?] = [
            "capability": capability.isEmpty ? InspectorFieldCoding.removal : .string(capability),
        ]
        guard !capability.isEmpty, config["capability"]?.stringValue != capability else { return edits }
        if type == .deviceAction {
            if let stored = Capability(string: capability), let value = config["value"],
               !CapabilityValueModel.isTemplate(value),
               !CapabilityValueModel.accepts(value, for: stored, on: deviceType)
            {
                edits["value"] = .some(InspectorFieldCoding.removal)
            }
            return edits
        }
        guard type == .deviceEvent else { return edits }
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
    /// devices do not offer the stored capability, the first capability the list shows for them (``firstListed``),
    /// with the rules of ``edits(choosing:in:type:capabilityNames:)``. While the Home has not loaded (or no chosen
    /// device is in it) nothing can be judged, and when the devices share no capability there is nothing to pick:
    /// in both cases only the devices change, so the stored capability stays (its field says why it does not fit).
    static func edits(
        choosingDevices ids: [String],
        field: FieldSchema,
        in config: [String: JSONValue],
        type: ActionType,
        devices: [Device]
    ) -> [String: JSONValue?] {
        var edits = InspectorFieldCoding.edits(forDevices: ids, field: field)
        let writableOnly = writableOnly(type: type, config: config)
        let chosen = devices.filter { ids.contains($0.id.rawValue) }
        let offered = AnyDeviceChoice.capabilityOptions(selection: ids, devices: devices, writableOnly: writableOnly)
            .filter { capability in !writableOnly || !chosen.contains { $0.readOnlyCapabilities.contains(capability) } }
        let resolved = !chosen.isEmpty || (AnyDeviceChoice.isAny(ids) && !devices.isEmpty)
        let current = config["capability"]?.stringValue ?? ""
        let deviceType = sharedType(of: chosen)
        if resolved, type == .deviceAction, let stored = Capability(string: current),
           offered.contains(stored), let value = config["value"], !CapabilityValueModel.isTemplate(value),
           !CapabilityValueModel.accepts(value, for: stored, on: deviceType)
        {
            // The capability stays, but its value is one these devices cannot take (a heater-cooler's Off).
            edits["value"] = .some(InspectorFieldCoding.removal)
        }
        guard resolved, !offered.contains(where: { $0.stringValue == current }),
              let first = firstListed(offered)
        else { return edits }
        let names = chosen.count == 1 ? chosen[0].capabilityNames : [:]
        let capability = Self.edits(
            choosing: first.stringValue, in: config, type: type, capabilityNames: names, deviceType: deviceType
        )
        edits.merge(capability) { own, _ in own }
        return edits
    }

    /// The type every one of `devices` has, `nil` when they differ or there are none: what narrows the words a
    /// Device Action can set (``Capability/writableValues(on:)``).
    static func sharedType(of devices: [Device]) -> DeviceType? {
        guard let type = devices.first?.type, devices.allSatisfy({ $0.type == type }) else { return nil }
        return type
    }

    /// Whether the step's Capability row offers only capabilities that can be set: a Device Action in Set state.
    static func writableOnly(type: ActionType, config: [String: JSONValue]) -> Bool {
        ActionSchemas.visibleFields(for: type, config: config).first { $0.kind == .capability }?.writableOnly ?? false
    }

    /// The edits for choosing the Device Action mode `mode` (`set` or `get`), one edit and so one undo step;
    /// choosing the mode already in force writes nothing. Set state is stored by removing `mode` (absent reads as
    /// `set`), so a Flow switched to Get state and back is byte-identical to one never switched. To Get state:
    /// `mode: "get"` and `value`, `verify`, `transition_ms` removed (templates included: Get state reads none of
    /// them). To Set state: `device_id: "any"` is removed (only valid in Get state), and a stored capability that
    /// cannot be set is replaced by the first Control the remaining devices share (``firstListed``), else removed.
    static func edits(
        choosingMode mode: String, in config: [String: JSONValue], devices: [Device]
    ) -> [String: JSONValue?] {
        let set = DeviceActionConfig.Mode.set.rawValue
        let current = config["mode"].flatMap { $0.isNull ? nil : $0.stringValue } ?? set
        guard mode != current else { return [:] }
        guard mode == set else {
            return [
                "mode": .string(mode), "value": InspectorFieldCoding.removal,
                "verify": InspectorFieldCoding.removal, "transition_ms": InspectorFieldCoding.removal,
            ]
        }
        var edits: [String: JSONValue?] = ["mode": InspectorFieldCoding.removal]
        var ids = InspectorFieldCoding.deviceIDs(in: config)
        if AnyDeviceChoice.isAny(ids), config["device_ids"] == nil {
            edits["device_id"] = .some(InspectorFieldCoding.removal)
            ids = []
        }
        guard let stored = config["capability"]?.stringValue, !stored.isEmpty,
              Capability(string: stored)?.isWritable != true
        else { return edits }
        let chosen = devices.filter { ids.contains($0.id.rawValue) }
        let offered = CapabilityFilter.options(chosen: chosen, writableOnly: true)
        if !chosen.isEmpty, let first = firstListed(offered) {
            edits["capability"] = .string(first.stringValue)
        } else {
            edits["capability"] = .some(InspectorFieldCoding.removal)
        }
        return edits
    }

    /// The first of `offered` in the capability list's order (``CapabilityListing``): Controls, then Readings
    /// (Battery last), then Other characteristics.
    static func firstListed(_ offered: [Capability]) -> Capability? {
        CapabilityListing.listOrder(offered).first
    }
}
