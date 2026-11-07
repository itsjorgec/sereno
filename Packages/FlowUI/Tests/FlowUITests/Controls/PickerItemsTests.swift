// PickerItemsTests — the capability list's model (D-89): Controls, Readings, Other in that order with live values;
// in a Device Action what cannot be set is listed dimmed with the reason; unnamed characteristics read
// "Characteristic 1B1515F2" under Other; several devices, "Any device", a capability the device lacks, search, the
// footer, and the keyboard.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

struct PickerItemsTests {
    private let vendor = "1B1515F2-6A3B-4C0E-9F47-2D5E8A1C7B90"

    private var light: Device {
        Device(
            id: DeviceFixtures.id(10), backend: "homekit", name: "Dining Lights", room: "Dining Room", type: .light,
            capabilities: [.brightness, .battery, .onOff, .custom(vendor), .custom("66")], reachable: true,
            lastSeen: nil, state: ["on_off": true, "brightness": 75, "battery": 40, "custom(66)": 3],
            capabilityNames: ["custom(66)": "Rotation Speed"]
        )
    }

    private func titles(_ listing: CapabilityListing) -> [String] {
        listing.sections.map(\.title)
    }

    @Test("A device in a trigger: Controls, Readings (Battery last), Other; every row choosable, with its value")
    func triggerGroups() {
        let listing = CapabilityListing.make(scope: .device(light), mode: .trigger, selection: "brightness")
        #expect(titles(listing) == ["Controls", "Readings", "Other"])
        #expect(listing.sections[0].rows.map(\.id) == ["on_off", "brightness"])
        #expect(listing.sections[0].help == "a Flow can set these")
        #expect(listing.sections[1].rows.map(\.id) == ["battery"])
        #expect(listing.sections[1].help == "read only")
        #expect(listing.sections[2].help == "as HomeKit sends them")
        let choosable = listing.rows.allSatisfy(\.isChoosable)
        #expect(choosable)
        #expect(listing.rows.map(\.valueText) == ["On", "75%", "40%", "—", "3"])
        #expect(listing.note == nil && !listing.showsSearch)
    }

    @Test("Other reads HomeKit's own name, else \"Characteristic\" and the first 8 characters of the id")
    func otherNaming() {
        let other = CapabilityListing.make(scope: .device(light), mode: .trigger).sections[2]
        #expect(other.title == "Other")
        #expect(Set(other.rows.map(\.name)) == ["Characteristic 1B1515F2", "Rotation Speed"])
        #expect(!other.rows.contains { $0.name.contains("Vendor") })
    }

    @Test("A Device Action lists what cannot be set, dimmed, with the reason; the keys skip it")
    func actionDimsWithReason() {
        let listing = CapabilityListing.make(scope: .device(light), mode: .action, selection: "brightness")
        #expect(titles(listing) == ["Controls", "Readings", "Other"])
        #expect(listing.sections[0].help == "this step can set these")
        #expect(listing.sections[1].help == "read only, cannot be set")
        #expect(listing.sections[2].help == "cannot be set")
        #expect(listing.sections[1].rows.allSatisfy { !$0.isChoosable && $0.reason == "read only, cannot be set" })
        #expect(listing.sections[2].rows.allSatisfy { !$0.isChoosable && $0.reason == "cannot be set" })
        #expect(listing.targets == ["on_off", "brightness"])
        #expect(listing.sections[1].rows[0].spoken == "Battery, 40%. Read only, cannot be set.")
    }

    @Test("A Device Action on a device with nothing to set says so above the dimmed list")
    func nothingToSet() {
        let listing = CapabilityListing.make(scope: .device(DeviceFixtures.motion), mode: .action)
        #expect(listing.note == "Nothing on this device can be set.")
        #expect(titles(listing) == ["Readings"])
        #expect(listing.targets.isEmpty)
    }

    @Test("An unreachable device's values are last known ones, in quieter text")
    func unreachableQuiet() {
        let listing = CapabilityListing.make(scope: .device(DeviceFixtures.climate), mode: .trigger)
        let quiet = listing.rows.allSatisfy(\.isQuiet)
        #expect(quiet)
        #expect(listing.rows.first?.valueText == "21.3 °C")
    }

    @Test("Several devices: what all share with the spread; what some lack is listed and cannot be chosen")
    func severalDevices() {
        var desk = DeviceFixtures.lamp
        desk.id = DeviceFixtures.id(11)
        desk.capabilities = [.onOff, .brightness]
        desk.state = ["on_off": true, "brightness": 40]
        let scope = CapabilityListScope.make(
            selection: [DeviceFixtures.lamp.id.rawValue, desk.id.rawValue], devices: [DeviceFixtures.lamp, desk]
        )
        let listing = CapabilityListing.make(scope: scope, mode: .action)
        #expect(titles(listing) == ["Controls", "Not on every device"])
        #expect(listing.sections[0].help == "on all 2 devices")
        #expect(listing.sections[0].rows.map(\.valueText) == ["2 on", "40% to 60%"])
        let missing = listing.sections[1].rows
        #expect(missing.map(\.id) == ["color_temperature"] && missing[0].valueText == "1 of 2")
        #expect(!missing[0].isChoosable)
        #expect(listing.targets == ["on_off", "brightness"])
    }

    @Test("Any device: every capability some device reports, with how many report it")
    func anyDevice() {
        let scope = CapabilityListScope.make(selection: ["any"], devices: DeviceFixtures.all)
        let listing = CapabilityListing.make(scope: scope, mode: .trigger)
        let rows = Dictionary(uniqueKeysWithValues: listing.rows.map { ($0.id, $0.valueText) })
        #expect(rows["on_off"] == "1 device" && rows["battery"] == "1 device" && rows["humidity"] == "1 device")
        #expect(titles(listing) == ["Controls", "Readings", "Other"])
        #expect(!listing.showsSearch, "nine capabilities fit without a search")
        let long = CapabilityListing.make(scope: .any(DeviceFixtures.all + [DeviceFixtures.hub]), mode: .trigger)
        #expect(long.rows.count >= CapabilityListing.searchThreshold && long.showsSearch, "long enough to need one")
    }

    @Test("Search filters by name and identifier; nothing matching says so")
    func search() {
        let scope = CapabilityListScope.make(selection: ["any"], devices: DeviceFixtures.all)
        let hum = CapabilityListing.make(scope: scope, mode: .trigger, query: "hum")
        #expect(hum.rows.map(\.id) == ["humidity"] && hum.showsSearch)
        let slug = CapabilityListing.make(scope: scope, mode: .trigger, query: "color_temp")
        #expect(slug.rows.map(\.id) == ["color_temperature"])
        let none = CapabilityListing.make(scope: scope, mode: .trigger, query: "porch")
        #expect(none.sections.isEmpty && none.empty == "No capability matches \u{201C}porch\u{201D}.")
    }

    @Test("A stored capability the device lacks stays at the top, struck, and cannot be chosen")
    func goneCapability() {
        let listing = CapabilityListing.make(
            scope: .device(DeviceFixtures.lock),
            mode: .action,
            selection: "color_temperature"
        )
        #expect(listing.sections.first?.kind == .gone)
        #expect(listing.sections.first?.rows.first?.valueText == "not on this device")
        #expect(listing.targets == ["lock"])
        #expect(CapabilityListKeys.initial(listing, selection: "color_temperature") == "lock")
    }

    @Test("Nothing chosen or the Home not loaded: the standard list without values")
    func noDevice() {
        #expect(CapabilityListScope.make(selection: [DeviceFixtures.lamp.id.rawValue], devices: []) == .none)
        #expect(CapabilityListScope.make(selection: [], devices: DeviceFixtures.all) == .none)
        let listing = CapabilityListing.make(scope: .none, mode: .trigger)
        #expect(listing.rows.count == Capability.standard.count)
        #expect(listing.rows.allSatisfy { $0.value == .none })
    }

    @Test("The footer gives the identifier and the kind of value")
    func footer() {
        #expect(CapabilityListing.footer(for: .brightness) == ("brightness", "number, 0 to 100%"))
        #expect(CapabilityListing.footer(for: .humidity) == ("humidity", "number, in %"))
        #expect(CapabilityListing.footer(for: .onOff).kind == "true or false")
        #expect(CapabilityListing.footer(for: .contact).kind == "open or closed")
        #expect(CapabilityListing.footer(for: .lock).kind == "one of 4 states")
        #expect(CapabilityListing.footer(for: .custom(vendor)) == (vendor, "HomeKit characteristic"))
    }

    @Test("Keyboard: ↑ ↓ walk choosable rows only and clamp; ↩ chooses the highlight, never a dimmed row")
    func keyboard() {
        let listing = CapabilityListing.make(scope: .device(light), mode: .action, selection: "brightness")
        #expect(CapabilityListKeys.initial(listing, selection: "brightness") == "brightness")
        #expect(CapabilityListKeys.initial(listing, selection: "battery") == "on_off", "a dimmed choice is skipped")
        #expect(CapabilityListKeys.move("brightness", by: 1, in: listing) == "brightness", "clamped, Battery skipped")
        #expect(CapabilityListKeys.move("brightness", by: -1, in: listing) == "on_off")
        #expect(CapabilityListKeys.move(nil, by: -1, in: listing) == "brightness")
        #expect(CapabilityListKeys.submit("brightness", in: listing) == "brightness")
        #expect(CapabilityListKeys.submit("battery", in: listing) == nil)
        let searched = CapabilityListing.make(scope: .device(light), mode: .trigger, query: "bat")
        #expect(CapabilityListKeys.keep("brightness", in: searched) == "battery")
    }

    @Test("The closed field: glyph and name; a capability the device lacks keeps its name with the reason")
    func closedField() {
        let field = CapabilityFieldDisplay.make(
            selection: "brightness",
            offered: [.onOff, .brightness],
            scope: .device(light)
        )
        #expect(field.title == "Brightness" && field.glyph == "sun.max" && field.warning == nil)
        let battery = CapabilityFieldDisplay.make(selection: "battery", offered: [.battery], scope: .device(light))
        #expect(battery.glyph == "battery.50percent", "Battery's glyph follows its level")
        let readOnly = CapabilityFieldDisplay.make(selection: "battery", offered: [.onOff], scope: .device(light))
        #expect(readOnly.tone == .warning)
        #expect(readOnly.warning == "Battery is read only on Dining Lights, so this step cannot set it. "
            + "Choose one of its Controls.")
        let gone = CapabilityFieldDisplay.make(
            selection: "color_temperature", offered: [.lock], scope: .device(DeviceFixtures.lock)
        )
        #expect(gone.title == "Color temperature" && gone.tone == .warning)
        #expect(gone
            .warning == "Front Door does not report Color temperature. Choose another capability, or another device.")
        let empty = CapabilityFieldDisplay.make(selection: "", offered: [.onOff], scope: .none)
        #expect(empty.title == "Choose a capability…" && empty.tone == .placeholder)
        let loading = CapabilityFieldDisplay.make(selection: "custom(1)", offered: Capability.standard, scope: .none)
        #expect(loading.warning == nil, "nothing is judged before the Home loads")
    }

    @Test("PopupItem defaults keep old call sites working")
    func popupItemDefaults() {
        let item = PopupItem("a", title: "Alpha")
        #expect(item.detail == nil)
        #expect(item.section == nil)
    }

    // MARK: - Read only per device (D-113)

    private var fan: Device {
        Device(
            id: DeviceFixtures.id(11), backend: "homekit", name: "Ceiling Fan", room: "Bedroom", type: .fan,
            capabilities: [.onOff, .fanSpeed, .fanDirection], reachable: true, lastSeen: nil,
            state: ["on_off": true, "fan_speed": 40, "fan_direction": "clockwise"],
            readOnlyCapabilities: [.fanDirection]
        )
    }

    @Test("A Control the device marks read-only reads Read only; a Device Action cannot choose it, a trigger can")
    func readOnlyControlRow() throws {
        let action = CapabilityListing.make(scope: .device(fan), mode: .action)
        let controls = try #require(action.sections.first { $0.kind == .controls })
        let direction = try #require(controls.rows.first { $0.capability == .fanDirection })
        #expect(direction.valueText == "Clockwise · Read only")
        #expect(!direction.isChoosable)
        #expect(direction.spoken == "Fan direction, Clockwise · Read only. Read only on this device, cannot be set.")
        #expect(!action.targets.contains("fan_direction") && action.targets.contains("fan_speed"))
        #expect(controls.rows.first { $0.capability == .fanSpeed }?.valueText == "40%")
        let trigger = CapabilityListing.make(scope: .device(fan), mode: .trigger)
        let row = try #require(trigger.rows.first { $0.capability == .fanDirection })
        #expect(row.isChoosable && row.valueText == "Clockwise · Read only")
        var onlyDirection = fan
        onlyDirection.capabilities = [.fanDirection]
        #expect(CapabilityListing.make(scope: .device(onlyDirection), mode: .action).note
            == CapabilityListText.nothingToSet)
    }
}
