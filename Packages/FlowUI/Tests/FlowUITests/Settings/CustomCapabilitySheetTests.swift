// CustomCapabilitySheetTests — the custom capability sheet's state (D-131, ADR 0037 §1 to §3) as the pure
// `CustomCapabilityDraft`: defaults from HomeKit's metadata, inline validation (name used, standard name, range,
// repeated list value, numbers that do not parse), Treat-as filtering by kind and unit with the Readings / Controls
// groups, Writable disabled under HomeKit's read-only flag, the confirm when Flows rely on the treated slug, and the
// footer wording.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Settings — custom capability sheet (D-131)")
struct CustomCapabilitySheetTests {
    typealias Fixture = CapabilityFixtures

    static func row(
        _ id: String = Fixture.consumptionID, alias: CapabilityAlias? = nil, homeKitName: String? = nil,
        metadata: HAPMetadata? = nil, readOnly: Bool = false
    ) -> CustomCapabilityRow {
        CustomCapabilityRow(
            id: id, alias: alias, homeKitName: homeKitName, devices: [], lastValue: nil, metadata: metadata,
            isReadOnly: readOnly
        )
    }

    // MARK: Defaults

    @Test("a float with a range defaults to Number with HomeKit's range, step and unit; the name starts empty")
    func numberDefaults() {
        let draft = CustomCapabilityDraft(row: Self.row(metadata: Fixture.consumptionMetadata))
        #expect(draft.kind == .number)
        #expect(draft.minimum == "0" && draft.maximum == "3680" && draft.step == "0.1")
        #expect(draft.unit == "W")
        #expect(draft.name.isEmpty)
        #expect(draft.nameHelp == "HomeKit calls it “Characteristic E9A1C40D”.")
        #expect(!draft.writable && !draft.hidden)
    }

    @Test("an integer with valid values defaults to List, one row per value; HomeKit's name is the starting name")
    func listDefaults() {
        let draft = CustomCapabilityDraft(row: Self.row(
            Fixture.vibrationID, homeKitName: "Vibration level", metadata: Fixture.vibrationMetadata
        ))
        #expect(draft.kind == .list)
        #expect(draft.listRows.map(\.raw) == ["0", "1", "2"])
        #expect(draft.name == "Vibration level")
        #expect(draft.nameHelp == "HomeKit calls it “Vibration level”.")
        #expect(draft.validValuesHint == "from HomeKit’s valid values: 0, 1, 2")
    }

    @Test("a bool defaults to Toggle, a string to Text; every segment stays selectable")
    func otherDefaults() {
        #expect(CustomCapabilityDraft(row: Self.row(metadata: HAPMetadata(format: "bool"))).kind == .toggle)
        #expect(CustomCapabilityDraft(row: Self.row(metadata: HAPMetadata(format: "string"))).kind == .text)
        var draft = CustomCapabilityDraft(row: Self.row(metadata: HAPMetadata(format: "string")))
        draft.setKind(.number)
        #expect(draft.kind == .number && draft.minimum.isEmpty)
        var listed = CustomCapabilityDraft(row: Self.row(metadata: Fixture.vibrationMetadata))
        listed.setKind(.number)
        listed.setKind(.list)
        #expect(listed.listRows.count == 3, "rows kept across a kind change")
    }

    @Test("a stored alias fills the sheet from itself, not from metadata")
    func storedAlias() {
        let alias = CapabilityAlias(
            characteristic: Fixture.consumptionID, name: "Power", unit: "kW", kind: .text, writable: true, hidden: true
        )
        let draft = CustomCapabilityDraft(row: Self.row(alias: alias, metadata: Fixture.consumptionMetadata))
        #expect(draft.name == "Power" && draft.unit == "kW" && draft.kind == .text)
        #expect(draft.writable && draft.hidden)
        #expect(draft.alias == alias)
    }

    // MARK: Validation

    @Test("validation: name used, standard name, range inverted, step, repeated list value, not a number")
    func validation() {
        var draft = CustomCapabilityDraft(row: Self.row(metadata: Fixture.consumptionMetadata))
        #expect(draft.messages(otherNames: []).isEmpty, "an untouched empty name is not reported")
        #expect(!draft.canSave(otherNames: []))
        draft.nameTouched = true
        #expect(draft.messages(otherNames: [])[.name] == [CapabilityAlias.Problem.nameEmpty.message])
        draft.name = "consumption"
        #expect(draft.messages(otherNames: ["Consumption"])[.name] == [CapabilityAlias.Problem.nameTaken.message])
        draft.name = "Temperature"
        #expect(draft.messages(otherNames: [])[.name]?.first?.contains("standard capability") == true)
        draft.name = "Draw"
        draft.minimum = "10"
        draft.maximum = "5"
        #expect(draft.messages(otherNames: [])[.range] == [CapabilityAlias.Problem.numberRangeInverted.message])
        draft.maximum = "abc"
        #expect(draft.messages(otherNames: [])[.range] == [CapabilityAlias.Problem.numberNotFinite.message])
        draft.maximum = "50"
        draft.step = "0"
        #expect(draft.messages(otherNames: [])[.step] == [CapabilityAlias.Problem.numberStepNotPositive.message])
        draft.step = "1"
        #expect(draft.canSave(otherNames: []))
        draft.setKind(.list)
        draft.listRows = [.init(raw: "1", label: "A"), .init(raw: "1", label: "B")]
        #expect(draft.messages(otherNames: [])[.values] == [CapabilityAlias.Problem.listRawDuplicate.message])
        draft.listRows = []
        #expect(draft.messages(otherNames: [])[.values] == [CapabilityAlias.Problem.listEmpty.message])
    }

    @Test("a standard name is allowed when the alias is treated as that capability")
    func standardNameWhenTreated() {
        var draft = CustomCapabilityDraft(row: Self.row(metadata: HAPMetadata(units: "celsius", format: "float")))
        draft.name = "Temperature"
        draft.treatAs = .temperature
        #expect(draft.unit == "°C")
        #expect(draft.messages(otherNames: [])[.name] == nil)
    }

    // MARK: Treat as

    @Test("Treat as lists only matching kinds and units: none for W, readings and controls for °C, booleans for Toggle")
    func treatAsFiltering() {
        var draft = CustomCapabilityDraft(row: Self.row(metadata: Fixture.consumptionMetadata))
        #expect(draft.treatAsOptions.isEmpty)
        #expect(draft.treatAsHelp == "No standard capability is a number in W.")
        draft.setUnit("°C")
        let groups = draft.treatAsGroups
        #expect(groups.map(\.title) == ["Readings · number in °C", "Controls · needs Writable"])
        #expect(groups.first?.options == [.temperature])
        #expect(groups.last?.options.contains(.targetTemperature) == true)
        #expect(groups.last?.isEnabled == false, "controls wait for Writable")
        #expect(draft.treatAsHelp.hasPrefix("Gives the device the standard control"))
        draft.writable = true
        #expect(draft.treatAsGroups.last?.isEnabled == true)
        draft.setKind(.toggle)
        #expect(draft.treatAsOptions.allSatisfy { $0.valueKind == .boolean })
        #expect(!draft.treatAsOptions.isEmpty)
        draft.setKind(.text)
        #expect(draft.treatAsOptions.isEmpty)
        #expect(draft.treatAsHelp == "No standard capability is text.")
        draft.setKind(.list)
        #expect(draft.treatAsHelp == "No standard capability is a list.")
    }

    @Test("a kind or unit change clears a Treat as that no longer agrees; a control needs Writable")
    func treatAsKeptConsistent() {
        var draft = CustomCapabilityDraft(row: Self.row(metadata: HAPMetadata(units: "celsius", format: "float")))
        draft.name = "Probe"
        draft.treatAs = .targetTemperature
        #expect(draft.messages(otherNames: [])[.treatAs] == ["Turn Writable on to treat it as a control."])
        draft.writable = true
        #expect(draft.messages(otherNames: [])[.treatAs] == nil)
        draft.setUnit("W")
        #expect(draft.treatAs == nil)
        draft.setUnit("°C")
        draft.treatAs = .temperature
        draft.setKind(.text)
        #expect(draft.treatAs == nil)
    }

    // MARK: Writable

    @Test("Writable is off by default and stays off and disabled when HomeKit marks it read only")
    func writableReadOnly() {
        let alias = CapabilityAlias(
            characteristic: Fixture.vibrationID, name: "Shake", kind: .toggle, writable: true
        )
        let draft = CustomCapabilityDraft(row: Self.row(Fixture.vibrationID, alias: alias, readOnly: true))
        #expect(draft.isReadOnly)
        #expect(!draft.writable)
        var forced = draft
        forced.writable = true
        #expect(forced.alias?.writable == false, "the read-only flag wins")
        #expect(forced.treatAsGroups.last?.isEnabled ?? false == false)
        #expect(CustomCapabilitySheetText.readOnly == "HomeKit marks it read only")
    }

    // MARK: Confirm

    @Test("Save asks first when Kind or Treat as change while Flows use the treated slug")
    func confirm() {
        let alias = CapabilityAlias(
            characteristic: Fixture.consumptionID, name: "Probe", unit: "°C",
            kind: .number(min: nil, max: nil, step: nil), treatAs: .temperature
        )
        let usage = CustomCapabilityFlowUsage(
            treated: .temperature, deviceNames: ["Eve Weather"], flowNames: ["Night heating", "Morning"]
        )
        var draft = CustomCapabilityDraft(row: Self.row(alias: alias))
        #expect(!draft.needsConfirm(usage: usage), "nothing changed")
        draft.name = "Probe 2"
        #expect(!draft.needsConfirm(usage: usage), "a rename keeps the Flows working")
        draft.treatAs = nil
        #expect(draft.needsConfirm(usage: usage))
        #expect(!draft.needsConfirm(usage: nil))
        draft.treatAs = .temperature
        draft.setKind(.text)
        #expect(draft.needsConfirm(usage: usage))
        #expect(usage.confirmText
            == "2 Flows use Temperature on Eve Weather through this alias: Night heating, Morning")
    }

    @Test("Flow usage: only Flows naming the treated slug on a device that has it through this alias")
    func flowUsage() throws {
        let alias = CapabilityAlias(
            characteristic: Fixture.consumptionID, name: "Probe", unit: "°C",
            kind: .number(min: nil, max: nil, step: nil), treatAs: .temperature
        )
        let devices = Fixture.devices.map(CapabilityAliasTable([alias]).apply(to:))
        func flow(_ name: String, _ type: ActionType, _ config: [String: JSONValue]) -> Flow {
            Flow(
                slug: Slug(rawValue: name.lowercased().replacingOccurrences(of: " ", with: "_")) ?? "flow",
                name: name,
                actions: [Action(slug: "a", type: type, name: "A", config: config)]
            )
        }
        let flows = [
            flow("By id", .deviceEvent, ["device_id": .string(Fixture.plug.id.rawValue), "capability": "temperature"]),
            flow("By list", .deviceAction, [
                "device_ids": .array([.string(Fixture.sensor.id.rawValue), .string(Fixture.lamp.id.rawValue)]),
                "capability": "temperature", "value": 20,
            ]),
            flow("Any", .deviceEvent, ["device_id": "any", "capability": "temperature"]),
            flow("Other device", .deviceEvent, [
                "device_id": .string(Fixture.sensor.id.rawValue), "capability": "temperature",
            ]),
            flow("Custom slug", .deviceEvent, [
                "device_id": .string(Fixture.plug.id.rawValue), "capability": .string(Fixture.consumption.stringValue),
            ]),
        ]
        let usage = try #require(CustomCapabilityFlowUsage.compute(
            characteristic: Fixture.consumptionID, alias: alias, devices: devices, flows: flows
        ))
        #expect(usage.flowNames == ["Any", "By id", "By list"])
        #expect(usage.deviceNames == ["Eve Energy", "Living Room Lamp"])
        #expect(CustomCapabilityFlowUsage.compute(
            characteristic: Fixture.consumptionID, alias: Fixture.consumptionAlias, devices: devices, flows: flows
        ) == nil, "an untreated alias relies on nothing")
    }

    // MARK: Wording

    @Test("header and footer wording")
    func wording() {
        #expect(CustomCapabilitySheetText.onDevices(0) == "On no devices")
        #expect(CustomCapabilitySheetText.onDevices(1) == "On 1 device")
        #expect(CustomCapabilitySheetText.onDevices(3) == "On 3 devices")
        #expect(CustomCapabilitySheetText.usedBy(["Living Room Lamp", "Eve Energy", "Eve Energy"])
            == "Used by: Living Room Lamp, Eve Energy ×2")
        #expect(CustomCapabilitySheetText.flows(1) == "· 1 Flow")
        #expect(CustomCapabilitySheetText.flows(3) == "· 3 Flows")
    }
}
