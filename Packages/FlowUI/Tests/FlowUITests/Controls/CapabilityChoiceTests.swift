// CapabilityChoiceTests — picking another capability on a Device Event trigger (D-92 hand-off): a stored condition
// that no longer fits resets to "It changes" and clears its value; one that still fits is kept. A Device Action
// keeps a literal "Set to" value only when the new capability accepts it (a template always stays). Choosing devices
// picks a capability in the list's order, and keeps the stored one when the devices share nothing.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

struct CapabilityChoiceTests {
    private let removal = InspectorFieldCoding.removal

    @Test("A threshold on a number capability survives a change to another number capability")
    func keepsWhatFits() {
        let config: [String: JSONValue] = ["capability": "humidity", "condition": "greater_than", "value": 60]
        let edits = CapabilityChoice.edits(choosing: "temperature", in: config, type: .deviceEvent)
        #expect(edits == ["capability": .string("temperature")])
    }

    @Test("A condition that does not fit the new capability resets to \"changes\" and clears its value")
    func resetsWhatDoesNotFit() {
        let config: [String: JSONValue] = ["capability": "humidity", "condition": "greater_than", "value": 60]
        let edits = CapabilityChoice.edits(choosing: "motion", in: config, type: .deviceEvent)
        #expect(edits["capability"] == .some(.string("motion")))
        #expect(edits["condition"] == .some(.string("changed")))
        #expect(edits["value"] == .some(removal))
    }

    @Test("A folded state that the new capability also has is kept with its value")
    func keepsFoldedState() {
        let config: [String: JSONValue] = ["capability": "contact", "condition": "equals", "value": "open"]
        let edits = CapabilityChoice.edits(choosing: "target_position", in: config, type: .deviceEvent)
        #expect(edits == ["capability": .string("target_position")])
    }

    @Test("A folded state the new capability lacks resets")
    func resetsFoldedState() {
        let config: [String: JSONValue] = ["capability": "lock", "condition": "equals", "value": "secured"]
        let edits = CapabilityChoice.edits(choosing: "contact", in: config, type: .deviceEvent)
        #expect(edits["condition"] == .some(.string("changed")))
        #expect(edits["value"] == .some(removal))
    }

    @Test("\"It changes\" is kept; the same capability again stores only the capability")
    func onlyTheCapability() {
        let changes: [String: JSONValue] = ["capability": "humidity", "condition": "changed"]
        #expect(CapabilityChoice.edits(choosing: "motion", in: changes, type: .deviceEvent)
            == ["capability": .string("motion")])
        let same: [String: JSONValue] = ["capability": "humidity", "condition": "greater_than", "value": 60]
        #expect(CapabilityChoice.edits(choosing: "humidity", in: same, type: .deviceEvent)
            == ["capability": .string("humidity")])
        let action: [String: JSONValue] = ["capability": "on_off", "value": true]
        #expect(CapabilityChoice.edits(choosing: "", in: action, type: .deviceAction) == ["capability": removal])
    }

    // MARK: - Device Action "Set to"

    @Test("A Device Action's literal the new capability rejects is removed in the same edit")
    func actionDropsRejectedLiteral() {
        let action: [String: JSONValue] = ["capability": "on_off", "value": true]
        #expect(CapabilityChoice.edits(choosing: "brightness", in: action, type: .deviceAction)
            == ["capability": .string("brightness"), "value": removal])
        let level: [String: JSONValue] = ["capability": "brightness", "value": 140]
        #expect(
            CapabilityChoice.edits(choosing: "color_temperature", in: level, type: .deviceAction)
                == ["capability": .string("color_temperature")],
            "140 K is a number Color temperature accepts"
        )
        let lock: [String: JSONValue] = ["capability": "target_position", "value": "open"]
        #expect(CapabilityChoice.edits(choosing: "lock", in: lock, type: .deviceAction)
            == ["capability": .string("lock"), "value": removal])
        let jammed: [String: JSONValue] = ["capability": "on_off", "value": "jammed"]
        #expect(
            CapabilityChoice.edits(choosing: "lock", in: jammed, type: .deviceAction)["value"] == .some(removal),
            "a state a lock reports but cannot be set"
        )
    }

    @Test("A Device Action keeps a literal the new capability accepts, and any template")
    func actionKeepsAcceptedValue() {
        let level: [String: JSONValue] = ["capability": "brightness", "value": 40]
        #expect(
            CapabilityChoice.edits(choosing: "target_position", in: level, type: .deviceAction)
                == ["capability": .string("target_position"), "value": removal],
            "a number is not Open or Closed"
        )
        let template: [String: JSONValue] = ["capability": "on_off", "value": "{{ trigger.value }}"]
        #expect(CapabilityChoice.edits(choosing: "brightness", in: template, type: .deviceAction)
            == ["capability": .string("brightness")])
        let none: [String: JSONValue] = ["capability": "on_off"]
        #expect(CapabilityChoice.edits(choosing: "brightness", in: none, type: .deviceAction)
            == ["capability": .string("brightness")])
        let vendor: [String: JSONValue] = ["capability": "on_off", "value": true]
        #expect(
            CapabilityChoice.edits(choosing: "custom(66)", in: vendor, type: .deviceAction)
                == ["capability": .string("custom(66)")],
            "an Other characteristic takes any value"
        )
    }

    // MARK: - Choosing devices

    private static let lamp = Device(
        id: DeviceID(backend: "homekit", accessory: "L", service: "1"), backend: "homekit", name: "Lamp",
        room: "Living Room", type: .light, capabilities: [.onOff, .brightness], reachable: true, lastSeen: nil,
        state: ["on_off": true, "brightness": 60]
    )
    private static let lock = Device(
        id: DeviceID(backend: "homekit", accessory: "K", service: "1"), backend: "homekit", name: "Front Door",
        room: nil, type: .lock, capabilities: [.lock], reachable: true, lastSeen: nil, state: ["lock": "secured"]
    )
    /// Raw order puts an Other characteristic and a reading before the Control the list shows first.
    private static let hub = Device(
        id: DeviceID(backend: "homekit", accessory: "H", service: "1"), backend: "homekit", name: "Sensor Hub",
        room: "Hall", type: .sensor, capabilities: [.custom("66"), .battery, .motion], reachable: true,
        lastSeen: nil, state: ["custom(66)": 3, "battery": 80, "motion": false]
    )

    private func field(_ type: ActionType) throws -> FieldSchema {
        try #require(ActionSchemas.fields(for: type).first { $0.kind == .device })
    }

    @Test("Ticking a device that shares no Control keeps the stored capability; unticking leaves a working step")
    func emptyIntersectionKeepsCapability() throws {
        let field = try field(.deviceAction)
        let home = [Self.lamp, Self.lock]
        let config: [String: JSONValue] = [
            "device_id": .string(Self.lamp.id.rawValue),
            "capability": "on_off",
            "value": true,
        ]
        let both = [Self.lamp.id.rawValue, Self.lock.id.rawValue]
        let ticked = CapabilityChoice.edits(
            choosingDevices: both, field: field, in: config, type: .deviceAction, devices: home
        )
        #expect(ticked["capability"] == nil, "the capability is not touched: \(ticked)")
        #expect(ticked["value"] == nil)
        var after = config
        for (key, value) in ticked {
            if let value {
                after[key] = value
            } else {
                after.removeValue(forKey: key)
            }
        }
        let unticked = CapabilityChoice.edits(
            choosingDevices: [Self.lamp.id.rawValue], field: field, in: after, type: .deviceAction, devices: home
        )
        #expect(unticked["capability"] == nil, "on_off is the lamp's own again")
        #expect(after["capability"] == "on_off" && after["value"] == true)
    }

    @Test("Three devices with nothing in common keep the capability too")
    func severalWithNothingShared() throws {
        let field = try field(.deviceEvent)
        let config: [String: JSONValue] = [
            "device_id": .string(Self.lamp.id.rawValue),
            "capability": "brightness",
            "condition": "greater_than",
            "value": 50,
        ]
        let edits = CapabilityChoice.edits(
            choosingDevices: [Self.lamp.id.rawValue, Self.lock.id.rawValue, Self.hub.id.rawValue], field: field,
            in: config, type: .deviceEvent, devices: [Self.lamp, Self.lock, Self.hub]
        )
        #expect(edits["capability"] == nil && edits["condition"] == nil && edits["value"] == nil, "\(edits)")
    }

    @Test("The capability picked for new devices is the first the list shows: Controls, then Readings, then Other")
    func autoPickInListOrder() throws {
        let field = try field(.deviceEvent)
        let config: [String: JSONValue] = ["device_id": .string(Self.lamp.id.rawValue), "capability": "brightness"]
        let edits = CapabilityChoice.edits(
            choosingDevices: [Self.hub.id.rawValue], field: field, in: config, type: .deviceEvent,
            devices: [Self.lamp, Self.hub]
        )
        #expect(edits["capability"] == .some(.string("motion")), "not the Other characteristic: \(edits)")
        #expect(CapabilityChoice.firstListed([.custom("66"), .battery, .motion, .onOff]) == .onOff)
        #expect(CapabilityChoice.firstListed([.custom("66"), .battery]) == .battery)
        #expect(CapabilityChoice.firstListed([.custom("66")]) == .custom("66"))
        #expect(CapabilityChoice.firstListed([]) == nil)
    }

    // MARK: - Capability set v2 (ADR 0034 §5, D-113)

    private static let heater = Device(
        id: DeviceID(backend: "homekit", accessory: "HC", service: "1"), backend: "homekit", name: "Office Heater",
        room: "Office", type: .heaterCooler, capabilities: [.onOff, .thermostatMode, .temperature], reachable: true,
        lastSeen: nil, state: ["on_off": true, "thermostat_mode": "heat", "temperature": 19]
    )
    private static let thermostat = Device(
        id: DeviceID(backend: "homekit", accessory: "TH", service: "1"), backend: "homekit", name: "Hall Thermostat",
        room: "Hall", type: .thermostat, capabilities: [.thermostatMode, .targetTemperature], reachable: true,
        lastSeen: nil, state: ["thermostat_mode": "off", "target_temperature": 20]
    )
    private static let fan = Device(
        id: DeviceID(backend: "homekit", accessory: "F", service: "1"), backend: "homekit", name: "Ceiling Fan",
        room: "Bedroom", type: .fan, capabilities: [.fanDirection, .onOff], reachable: true, lastSeen: nil,
        state: ["fan_direction": "clockwise", "on_off": false], readOnlyCapabilities: [.fanDirection]
    )

    @Test("Choosing a heater-cooler drops a stored Off; a thermostat keeps it; the shared type decides")
    func heaterCoolerDropsOff() throws {
        let field = try field(.deviceAction)
        let home = [Self.heater, Self.thermostat]
        let config: [String: JSONValue] = [
            "device_id": .string(Self.thermostat.id.rawValue), "capability": "thermostat_mode", "value": "off",
        ]
        let heater = CapabilityChoice.edits(
            choosingDevices: [Self.heater.id.rawValue], field: field, in: config, type: .deviceAction, devices: home
        )
        #expect(heater["value"] == .some(removal), "\(heater)")
        #expect(heater["capability"] == nil)
        let thermostat = CapabilityChoice.edits(
            choosingDevices: [Self.thermostat.id.rawValue], field: field, in: config, type: .deviceAction,
            devices: home
        )
        #expect(thermostat["value"] == nil)
        let picked = CapabilityChoice.edits(
            choosing: "thermostat_mode", in: ["capability": "on_off", "value": "off"], type: .deviceAction,
            deviceType: .heaterCooler
        )
        #expect(picked["value"] == .some(removal))
        #expect(CapabilityChoice.sharedType(of: home) == nil)
        #expect(CapabilityChoice.sharedType(of: [Self.heater]) == .heaterCooler)
        #expect(CapabilityChoice.sharedType(of: []) == nil)
    }

    @Test("Choosing a device never re-picks a Control it marks read-only (D-113)")
    func readOnlyControlIsNotPicked() throws {
        let field = try field(.deviceAction)
        let config: [String: JSONValue] = ["device_id": .string(Self.lamp.id.rawValue), "capability": "brightness"]
        let edits = CapabilityChoice.edits(
            choosingDevices: [Self.fan.id.rawValue], field: field, in: config, type: .deviceAction,
            devices: [Self.lamp, Self.fan]
        )
        #expect(edits["capability"] == .some("on_off"), "fan_direction comes first but is read only: \(edits)")
    }
}

@Suite("Capability list: custom capability aliases (D-89, D-132)")
struct CapabilityListAliasTests {
    private let consumption = Capability.custom(DeviceFixtures.consumptionID)
    private let total = Capability.custom(DeviceFixtures.totalID)

    private func rows(_ listing: CapabilityListing, _ kind: CapabilityListSection.Kind) -> [CapabilityListRow] {
        listing.sections.first { $0.kind == kind }?.rows ?? []
    }

    @Test("a named alias is \"name · unit · Custom\" under Other; an unnamed one says \"not named\"")
    func namedAndUnnamedUnderOther() {
        let plug = DeviceFixtures.aliased(DeviceFixtures.tvPlug, [DeviceFixtures.consumption])
        let listing = CapabilityListing.make(scope: .device(plug), mode: .trigger)
        let other = rows(listing, .other)
        #expect(other.map(\.capability) == [consumption, total])
        #expect(other[0].name == "Consumption" && other[0].unit == "W" && other[0].isCustom && !other[0].isUnnamed)
        #expect(other[0].valueText == "42.6 W")
        #expect(other[0].spoken == "Consumption, Custom, 42.6 W.")
        #expect(other[1].name == "Total Consumption" && other[1].isUnnamed && !other[1].isCustom)
        #expect(other[1].unit == nil && other[1].valueText == "12.8", "raw, at most one decimal")
        #expect(other[1].spoken == "Total Consumption, not named, 12.8.")
        #expect(rows(listing, .controls).allSatisfy { !$0.isCustom && !$0.isUnnamed })
    }

    @Test("a treated alias sits in its standard group with the pill, and its custom leaves Other")
    func treatedInTheStandardGroup() {
        let sensor = DeviceFixtures.aliased(DeviceFixtures.ambientSensor, [DeviceFixtures.ambient])
        let listing = CapabilityListing.make(scope: .device(sensor), mode: .trigger)
        let readings = rows(listing, .readings)
        #expect(readings.map(\.capability) == [.temperature, .battery])
        #expect(readings[0].isCustom && readings[0].unit == nil && readings[0].name == "Temperature")
        #expect(!readings[1].isCustom)
        #expect(rows(listing, .other).isEmpty)
    }

    @Test("a hidden alias is not listed, on one device, several or Any device")
    func hiddenIsNotListed() {
        let plug = DeviceFixtures.aliased(
            DeviceFixtures.tvPlug, [DeviceFixtures.consumption, DeviceFixtures.hiddenTotal]
        )
        let one = CapabilityListing.make(scope: .device(plug), mode: .trigger)
        #expect(!one.rows.contains { $0.capability == total })
        let any = CapabilityListing.make(scope: .any([plug, DeviceFixtures.lamp]), mode: .trigger)
        #expect(!any.rows.contains { $0.capability == total })
        #expect(any.rows.first { $0.capability == consumption }.map { $0.name == "Consumption" && $0.isCustom }
            == true)
        let several = CapabilityListing.make(scope: .several([plug, DeviceFixtures.lamp]), mode: .trigger)
        #expect(!several.rows.contains { $0.capability == total })
        #expect(several.rows.first { $0.capability == consumption }?.isCustom == true)
    }

    @Test("the list ends with Name custom capabilities… except for a given list without devices")
    func lastRow() {
        let plug = DeviceFixtures.aliased(DeviceFixtures.tvPlug, [DeviceFixtures.consumption])
        #expect(CapabilityListing.make(scope: .device(plug), mode: .trigger).showsNameCustom)
        #expect(CapabilityListing.make(scope: .none, mode: .action).showsNameCustom)
        #expect(CapabilityListing.make(scope: .any([plug]), mode: .trigger).showsNameCustom)
        #expect(!CapabilityListing.make(scope: .offered([.onOff]), mode: .trigger).showsNameCustom)
        #expect(CapabilityListText.nameCustom == "Name custom capabilities\u{2026}")
        let listing = CapabilityListing.make(scope: .device(plug), mode: .trigger)
        #expect(!listing.targets.contains(CapabilityListText.nameCustom), "not a keyboard target")
        #expect(CapabilityPickerPopover.listHeight(listing, nameCustomRow: true)
            <= CapabilityPickerPopover.listHeight(listing))
    }
}
