// DevicePickerTests — the device picker's listing (D-88), its keyboard and the closed Device field in every state
// (D-87, D-94), all pure.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

/// A small Home after mockup 06: two "Back Door"s in Kitchen, an unreachable fan, a sensor with nothing to set, a
/// light with nothing in a room, and a hub under "Other accessories".
enum PickerHome {
    static func device(
        _ key: String, _ name: String, room: String?, type: DeviceType, _ capabilities: [Capability],
        state: [String: JSONValue] = [:], reachable: Bool = true, lastSeen: Date? = nil,
        capabilityNames: [String: String] = [:]
    ) -> Device {
        Device(
            id: DeviceID(backend: "homekit", accessory: key, service: "S"), backend: "homekit", name: name,
            room: room, type: type, capabilities: capabilities, reachable: reachable, lastSeen: lastSeen, state: state,
            capabilityNames: capabilityNames
        )
    }

    static let lock = device(
        "lock",
        "Back Door",
        room: "Kitchen",
        type: .lock,
        [.lock, .battery],
        state: ["lock": "secured", "battery": 28]
    )
    static let door = device(
        "door",
        "back door",
        room: "Kitchen",
        type: .sensor,
        [.contact, .battery],
        state: ["contact": "closed", "battery": 91]
    )
    static let kitchen = device(
        "kl",
        "Kitchen Lights",
        room: "Kitchen",
        type: .light,
        [.onOff, .brightness],
        state: ["on_off": false, "brightness": 0]
    )
    static let fan = device(
        "fan",
        "Ceiling Fan",
        room: "Office",
        type: .fan,
        [.onOff],
        state: ["on_off": false],
        reachable: false,
        lastSeen: Date(timeIntervalSince1970: 1000)
    )
    static let air = device(
        "air",
        "Office Air Monitor",
        room: "Office",
        type: .sensor,
        [.temperature, .co2],
        state: ["temperature": 22.8, "co2": 612]
    )
    static let patio = device("patio", "Patio Lights", room: nil, type: .light, [.onOff], state: ["on_off": false])
    static let hub = device(
        "hub",
        "Aqara Hub",
        room: "Living Room",
        type: .unknown,
        [.custom("66")],
        capabilityNames: ["custom(66)": "Security System Current State"]
    )
    static let all = [lock, door, kitchen, fan, air, patio, hub]

    static func id(_ device: Device) -> String {
        device.id.rawValue
    }
}

@MainActor
@Suite("Device picker listing (D-88)")
struct DevicePickerListingTests {
    private let home = PickerHome.all

    private func names(_ listing: DevicePickerListing) -> [String] {
        listing.visibleRows.map(\.device.name)
    }

    @Test("Rooms as headings in order, devices by name, No room last, Other accessories closed last")
    func groups() {
        let listing = DeviceListing.picker(devices: home)
        #expect(listing.sections.map(\.title) == ["Kitchen", "Office", "No room", "Other accessories"])
        #expect(listing.sections[0].rows.map(\.device.name).last == "Kitchen Lights")
        #expect(listing.sections[0].rows.count == 3)
        let other = try? #require(listing.sections.last)
        #expect(other?.kind == .otherAccessories && other?.isOpen == false && other?.count == 1)
        #expect(!names(listing).contains("Aqara Hub"), "closed: its rows are not walked")
        #expect(listing.footer == "7 devices")
        #expect(listing.empty == nil)
    }

    @Test("Other accessories opens on a click and on a search match inside it")
    func otherAccessories() {
        #expect(names(DeviceListing.picker(devices: home, otherExpanded: true)).last == "Aqara Hub")
        let matched = DeviceListing.picker(devices: home, query: "security")
        #expect(matched.sections.map(\.kind) == [.otherAccessories])
        #expect(matched.sections[0].isOpen && names(matched) == ["Aqara Hub"])
        #expect(
            !DeviceListing.picker(devices: home, query: "door").sections.contains { $0.kind == .otherAccessories },
            "a search that matches nothing in it leaves the group out"
        )
    }

    @Test("Search covers name, room, type and capability names; the named capability leads the readings")
    func search() {
        #expect(Set(names(DeviceListing.picker(devices: home, query: "back"))) == ["Back Door", "back door"])
        #expect(names(DeviceListing.picker(devices: home, query: "office")) == ["Ceiling Fan", "Office Air Monitor"])
        #expect(names(DeviceListing.picker(devices: home, query: "fan")) == ["Ceiling Fan"])
        let battery = DeviceListing.picker(devices: home, query: "battery")
        #expect(Set(names(battery)) == ["Back Door", "back door"])
        #expect(battery.visibleRows.allSatisfy { $0.lead == .battery })
        #expect(battery.footer == "2 of 7 devices")
        #expect(DeviceListing.picker(devices: home, query: "CO₂").visibleRows.first?.lead == .co2)
        #expect(
            DeviceListing.picker(devices: home, query: "back").visibleRows.allSatisfy { $0.lead == nil },
            "the device itself matched"
        )
        let row = DeviceListing.picker(devices: home, query: "battery").visibleRows[0]
        #expect(DevicePickerRowView.cell(row).readings.first?.capability == .battery)
    }

    @Test("Same name in one room adds the type, with the canvas's rule (case-insensitive name, same room)")
    func sameName() {
        #expect(DeviceListing.sameNameInRoom(home) == [PickerHome.id(PickerHome.lock), PickerHome.id(PickerHome.door)])
        let rows = DeviceListing.picker(devices: home).visibleRows
        #expect(Set(rows.filter(\.showsType).map(\.device.name)) == ["Back Door", "back door"])
        var elsewhere = PickerHome.door
        elsewhere.room = "Garage"
        #expect(DeviceListing.sameNameInRoom([PickerHome.lock, elsewhere]).isEmpty)
        let canvas = CanvasDeviceNames(devices: home)
        #expect(canvas.entry(PickerHome.id(PickerHome.lock))?.label == "Back Door (Lock)", "the canvas agrees")
    }

    @Test("Device Action: nothing to set is dimmed with the reason and cannot be chosen; a trigger can choose it")
    func nothingToSet() {
        let action = DeviceListing.picker(devices: home, mode: .action, otherExpanded: true)
        let dimmed = action.visibleRows.filter { !$0.isChoosable }
        #expect(Set(dimmed.map(\.device.name)) == ["back door", "Office Air Monitor", "Aqara Hub"])
        #expect(dimmed.allSatisfy { $0.reason == "Nothing to set" })
        #expect(
            action.visibleRows.contains { $0.device.name == "Ceiling Fan" && $0.isChoosable },
            "unreachable can still be chosen"
        )
        #expect(!DeviceListing.picker(devices: home, otherExpanded: true).visibleRows.contains { !$0.isChoosable })
        #expect(!DevicePickerKeys.targets(action).contains { $0.hasSuffix(PickerHome.id(PickerHome.air)) })
    }

    @Test("Any device comes first where the step allows it and while the search matches it")
    func anyDevice() {
        let listing = DeviceListing.picker(devices: home, allowsAny: true)
        #expect(listing.showsAny)
        #expect(DevicePickerKeys.targets(listing).first == DevicePickerKeys.anyID)
        #expect(!DeviceListing.picker(devices: home, query: "lamp", allowsAny: true).showsAny)
        #expect(!DeviceListing.picker(devices: home).showsAny)
    }

    @Test("Suggested lists the devices with the step's capability, room shown, settable only in an action")
    func suggested() {
        let trigger = DeviceListing.picker(devices: home, suggest: .onOff)
        let group = trigger.sections[0]
        #expect(group.kind == .suggested && group.title == "Suggested" && group.help == "report On / off")
        #expect(group.rows.map(\.device.name) == ["Ceiling Fan", "Kitchen Lights", "Patio Lights"])
        #expect(!group.rows.contains { !$0.showsRoom })
        #expect(trigger.sections[1].title == "Kitchen", "the rooms follow; a suggestion is also in its room")
        let co2 = DeviceListing.picker(devices: home, mode: .action, suggest: .co2)
        #expect(co2.sections.first?.kind != .suggested, "only the air monitor reports CO₂ and it has nothing to set")
        #expect(DeviceListing.picker(devices: home, mode: .action, suggest: .onOff).sections[0].help
            == "can set On / off")
        let many = (0 ..< 9).map { PickerHome.device("l\($0)", "Lamp \($0)", room: "Hall", type: .light, [.onOff]) }
        #expect(DeviceListing.picker(devices: many, suggest: .onOff).sections[0].rows.count == DeviceListing
            .suggestedLimit)
    }

    @Test("Loading before HomeKit connects, never No device matches; a search that matches nothing says so")
    func emptyStates() {
        let loading = DeviceListing.picker(devices: [], query: "porch", allowsAny: true)
        #expect(loading.empty == .loading && loading.empty?.title == "Loading devices…")
        #expect(loading.footer.isEmpty && !loading.showsAny)
        let none = DeviceListing.picker(devices: home, query: "porch")
        #expect(none.empty == .noMatch("porch"))
        #expect(none.empty?.title == "No device matches \u{201C}porch\u{201D}.")
        #expect(none.footer == "0 of 7 devices")
        #expect(DeviceListing.countText(1) == "1 device")
    }

    @Test("The list height follows the content and is capped at the picker height")
    func height() {
        let short = DeviceListing.picker(devices: home, query: "back")
        let tall = DevicePickerPopover.listHeight(DeviceListing.picker(devices: PickerHome.all + (0 ..< 40).map {
            PickerHome.device("x\($0)", "Lamp \($0)", room: "Hall", type: .light, [.onOff])
        }))
        let size = DesignTokens.Metrics.DevicePicker.self
        #expect(DevicePickerPopover.listHeight(short) < tall)
        #expect(tall + size.searchHeight + size.footerHeight + 2 * DesignTokens.Metrics.hairline <= size.height)
        #expect(size.width == 360 && size.height == 440 && size.rowTall == 44)
    }

    @Test("VoiceOver reads name, type, room, readings and reachability; Device Action adds the reason")
    func spoken() throws {
        let rows = DeviceListing.picker(devices: home, mode: .action).visibleRows
        let lock = try #require(rows.first { $0.device == PickerHome.lock })
        #expect(DevicePickerRowView
            .spoken(lock, mode: .action) == "Back Door, Lock, Kitchen. Lock Secured, Battery 28%. Reachable.")
        let air = try #require(rows.first { $0.device == PickerHome.air })
        #expect(DevicePickerRowView.spoken(air, mode: .action).hasSuffix("Reachable. Nothing to set."))
        let fan = try #require(rows.first { $0.device == PickerHome.fan })
        #expect(DevicePickerRowView.spoken(fan, mode: .action).contains("Unreachable"))
        #expect(DevicePickerRowView.dimmedReadings(air, mode: .action).count == 2)
        #expect(DevicePickerRowView.dimmedReadings(lock, mode: .action) == ["battery"], "only Controls stay primary")
        #expect(DevicePickerRowView.dimmedReadings(lock, mode: .trigger).isEmpty)
        #expect(DevicePickerRowView.dimmedReadings(fan, mode: .trigger) == ["on_off"], "last known, quieter")
    }
}

@Suite("Device picker keyboard (D-88)")
struct DevicePickerKeysTests {
    private let listing = DeviceListing.picker(devices: PickerHome.all, mode: .action)

    @Test("Arrows walk the choosable rows, skip headings and dimmed rows, and stop at the ends")
    func arrows() {
        let targets = DevicePickerKeys.targets(listing)
        #expect(targets.count == 5, "Back Door, Kitchen Lights, Ceiling Fan, Patio Lights, Other accessories")
        #expect(targets.last == DevicePickerKeys.otherHeaderID, "the closed group's header, not its rows")
        #expect(DevicePickerKeys.move(nil, by: 1, in: listing) == targets.first)
        #expect(DevicePickerKeys.move(nil, by: -1, in: listing) == targets.last)
        #expect(DevicePickerKeys.move(targets[0], by: 1, in: listing) == targets[1])
        #expect(DevicePickerKeys.move(targets[0], by: -1, in: listing) == targets[0])
        #expect(DevicePickerKeys.move(targets[4], by: 1, in: listing) == targets[4])
        #expect(DevicePickerKeys.keep("gone", in: listing) == targets.first)
        #expect(DevicePickerKeys.keep(targets[2], in: listing) == targets[2])
    }

    @Test("The highlight starts on the chosen device, else the first row")
    func initial() {
        let fan = PickerHome.id(PickerHome.fan)
        #expect(DevicePickerKeys.initial(listing, selection: [fan]).map { DevicePickerKeys.value(of: $0, in: listing) }
            == fan)
        #expect(DevicePickerKeys.initial(listing, selection: []) == DevicePickerKeys.targets(listing).first)
        let any = DeviceListing.picker(devices: PickerHome.all, allowsAny: true)
        #expect(DevicePickerKeys.initial(any, selection: ["any"]) == DevicePickerKeys.anyID)
    }

    @Test("Return chooses and closes; it never unticks; with several allowed it finishes")
    func submit() throws {
        let targets = DevicePickerKeys.targets(listing)
        let lamp = try #require(DevicePickerKeys.value(of: targets[1], in: listing))
        let single = DevicePickerKeys.submit(targets[1], in: listing, selection: [], allowsMultiple: false)
        #expect(single.selection == [lamp] && single.dismiss)
        let again = DevicePickerKeys.submit(targets[1], in: listing, selection: [lamp], allowsMultiple: false)
        #expect(again.selection == [lamp] && again.dismiss)
        let lock = PickerHome.id(PickerHome.lock)
        let multi = DevicePickerKeys.submit(targets[1], in: listing, selection: [lock], allowsMultiple: true)
        #expect(multi.selection == [lock, lamp] && multi.dismiss)
        let open = DevicePickerKeys.submit(targets[1], in: listing, selection: ["$device.porch"], allowsMultiple: true)
        #expect(open.selection == [lamp], "the open import entry is the one replaced")
        #expect(DevicePickerKeys.submit(nil, in: listing, selection: [lock], allowsMultiple: true) == ([lock], true))
    }

    @Test("Space ticks without closing on an empty search, or after an arrow key; otherwise it is typed")
    func space() throws {
        let targets = DevicePickerKeys.targets(listing)
        let row = targets[1]
        #expect(DevicePickerKeys.spaceTicks(query: "", highlight: row, arrowed: false, allowsMultiple: true))
        #expect(!DevicePickerKeys.spaceTicks(query: "", highlight: row, arrowed: true, allowsMultiple: false))
        #expect(!DevicePickerKeys.spaceTicks(query: "back", highlight: row, arrowed: false, allowsMultiple: true))
        #expect(DevicePickerKeys.spaceTicks(query: "back", highlight: row, arrowed: true, allowsMultiple: true))
        #expect(!DevicePickerKeys.spaceTicks(query: "", highlight: nil, arrowed: false, allowsMultiple: true))
        let lamp = try #require(DevicePickerKeys.value(of: targets[1], in: listing))
        #expect(DevicePickerKeys.tick(targets[1], in: listing, selection: []) == [lamp])
        #expect(DevicePickerKeys.tick(targets[1], in: listing, selection: [lamp]).isEmpty)
    }
}

@Suite("Device field (D-87, D-94)")
struct DeviceFieldDisplayTests {
    private let home = PickerHome.all
    private let now = Date(timeIntervalSince1970: 1000 + 2 * 86400)

    private func field(
        _ selection: [String], devices: [Device]? = nil, allowsAny: Bool = false, names: [String: String] = [:]
    ) -> DeviceFieldDisplay {
        DeviceFieldDisplay.make(
            selection: selection, devices: devices ?? home, allowsAny: allowsAny, now: now,
            lastKnownName: { names[$0] }
        )
    }

    @Test("A device: glyph, name, room; no line")
    func chosen() {
        let display = field([PickerHome.id(PickerHome.kitchen)])
        #expect(display.glyph == "lightbulb" && display.title == "Kitchen Lights" && display.detail == "Kitchen")
        #expect(display.tone == .normal && display.line == nil && display.chips.isEmpty)
        #expect(display.accessibilityValue == "Kitchen Lights, Kitchen")
        #expect(field([PickerHome.id(PickerHome.patio)]).detail == nil, "no room, nothing after the name")
    }

    @Test("Two devices in one room with one name: the type is added")
    func clash() {
        #expect(field([PickerHome.id(PickerHome.lock)]).detail == "Kitchen · Lock")
        #expect(field([PickerHome.id(PickerHome.door)]).detail == "Kitchen · Sensor")
    }

    @Test("Unreachable: the field keeps its text, the line says since when in danger")
    func unreachable() {
        let display = field([PickerHome.id(PickerHome.fan)])
        #expect(display.title == "Ceiling Fan" && display.tone == .danger)
        #expect(display.line == .init(text: "Unreachable · last seen 2 d ago", tone: .danger))
        var never = PickerHome.fan
        never.lastSeen = nil
        #expect(field([PickerHome.id(never)], devices: [never]).line?.text == "Unreachable")
    }

    @Test("Loading devices… while HomeKit connects, never the id and no line")
    func loading() {
        let display = field([PickerHome.id(PickerHome.lock)], devices: [])
        #expect(display.title == "Loading devices…" && display.tone == .placeholder && display.line == nil)
        #expect(field([PickerHome.id(PickerHome.lock), PickerHome.id(PickerHome.door)], devices: []).chips.isEmpty)
    }

    @Test("No longer in this Home: the last known name when there is one, else the wording without a name")
    func gone() {
        let id = "homekit:00000000-0000-4000-8000-0000000000A1:00000000-0000-4000-8000-0000000000B2"
        let unnamed = field([id])
        #expect(unnamed.title == "A device no longer in this Home" && unnamed.detail == nil)
        #expect(unnamed.tone == .warning && unnamed.glyph == DeviceFieldDisplay.warningGlyph)
        #expect(unnamed.line?.text
            == "This device is no longer in this Home. Choose another one, or add it back in the Home app.")
        let named = field([id], names: [id: "Hall Lamp"])
        #expect(named.title == "Hall Lamp" && named.detail == "left this Home")
        #expect(!unnamed.accessibilityValue.contains("homekit:"))
    }

    @Test("An import's open device: Choose a device, with the author's name in the line")
    func open() {
        let display = field(["$device.porch_lamp"])
        #expect(display.title == "Choose a device" && display.tone == .warning)
        #expect(
            display.line?.text == "This Flow was imported. Its author called this device \u{201C}porch_lamp\u{201D}; "
                + "choose one of yours to stand in for it."
        )
    }

    @Test("Any device and nothing chosen")
    func anyAndEmpty() {
        let any = field(["any"], allowsAny: true)
        #expect(any.title == "Any device" && any.detail == "every device that reports it")
        #expect(any.glyph == DeviceFieldDisplay.anyGlyph && any.line == nil)
        #expect(field(["any"]).title == "A device no longer in this Home", "a step without Any device")
        let empty = field([])
        #expect(empty.title == "Choose a device…" && empty.tone == .placeholder && empty.line == nil)
    }

    @Test("Several devices: the count and their rooms, a chip each, one line for what needs fixing")
    func several() {
        let ids = [PickerHome.id(PickerHome.kitchen), PickerHome.id(PickerHome.air), PickerHome.id(PickerHome.lock)]
        let display = field(ids)
        #expect(display.title == "3 devices" && display.detail == "Kitchen, Office" && display.line == nil)
        #expect(display.chips.map(\.text) == ["Kitchen Lights", "Office Air Monitor", "Back Door"])
        let withFan = field(ids + [PickerHome.id(PickerHome.fan)])
        #expect(withFan.line == .init(text: "Unreachable: Ceiling Fan", tone: .danger))
        let withGone = field(ids + ["homekit:GONE:1"], names: ["homekit:GONE:1": "Hall Lamp"])
        #expect(withGone.chips.last?.text == "Hall Lamp" && withGone.chips.last?.isWarning == true)
        #expect(withGone.line?.text == DeviceFieldText.goneCountLine(1) && withGone.tone == .warning)
        #expect(field(ids + ["homekit:GONE:1"]).chips.last?.text == "No longer in this Home")
        let withOpen = field(ids + ["$device.porch"])
        #expect(withOpen.chips.last?.text == "Choose a device · porch")
        #expect(withOpen.line?.text == DeviceFieldText.importLine(ref: "porch"))
        #expect(!(withGone.chips + withOpen.chips)
            .contains { $0.text.contains("homekit:") || $0.text.contains("$device") })
    }
}
