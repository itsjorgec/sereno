// Tests for the UIKit-free logic behind the field controls (task 6.3).

import DeviceKit
@testable import FlowEngine
@testable import FlowUI
import Foundation
import Testing

private func device(
    _ accessory: String, _ name: String, room: String?, type: DeviceType = .light,
    capabilities: [Capability] = [.onOff], reachable: Bool = true
) -> Device {
    Device(
        id: DeviceID(backend: "hk", accessory: accessory, service: "s"), backend: "hk", name: name, room: room,
        type: type, capabilities: capabilities, reachable: reachable, lastSeen: nil, state: [:]
    )
}

@Suite("DurationInput")
struct DurationInputTests {
    @Test(arguments: [
        ("30s", "30s"), ("5m", "5m"), ("2h", "2h"), ("1d", "1d"), ("90", "1m30s"), ("60", "1m"),
        ("3600", "1h"), ("1h30m", "1h30m"), (" 45 ", "45s"), ("86400", "1d"), ("0.5", "0.5s"),
        ("1d2h3m4s", "1d2h3m4s"),
    ])
    func normalises(input: String, expected: String) {
        let result = DurationInput.evaluate(input)
        #expect(result.normalized == expected)
        #expect(result.error == nil)
    }

    @Test(arguments: ["abc", "5 minutes", "-3", "0", "0s", "1m1h", "s"])
    func rejects(input: String) {
        let result = DurationInput.evaluate(input)
        #expect(result.normalized == nil)
        #expect(result.error != nil)
    }

    @Test func blankIsNeutral() {
        let result = DurationInput.evaluate("   ")
        #expect(result.normalized == nil)
        #expect(result.error == nil)
    }

    @Test(arguments: ["{{ trigger.delay }}", " {{ vars.wait }}s "])
    func acceptsATemplate(input: String) {
        let result = DurationInput.evaluate(input)
        #expect(result.isTemplate)
        #expect(result.error == nil)
        #expect(result.normalized == nil)
        #expect(FieldValueCoding.json(fromDurationText: input) == .string(input.trimmingCharacters(in: .whitespaces)))
    }

    @Test func aLiteralIsNotATemplate() {
        #expect(!DurationInput.evaluate("30s").isTemplate)
    }

    @Test func secondsAreReported() {
        #expect(DurationInput.evaluate("2m").seconds == 120)
    }
}

@Suite("FieldValueCoding")
struct FieldValueCodingTests {
    @Test func stringRoundTrip() {
        #expect(FieldValueCoding.string(from: FieldValueCoding.json(fromString: "héllo")) == "héllo")
        #expect(FieldValueCoding.string(from: nil) == "")
        #expect(FieldValueCoding.string(from: .null) == "")
        #expect(FieldValueCoding.string(from: .number(3)) == "3")
        #expect(FieldValueCoding.string(from: .bool(true)) == "true")
    }

    @Test(arguments: [0.0, 1, 60, -2, 2.5, 1e6])
    func numberRoundTrip(number: Double) {
        let json = FieldValueCoding.json(fromNumber: number)
        #expect(FieldValueCoding.number(from: json) == number)
        #expect(FieldValueCoding.parseNumber(FieldValueCoding.numberText(number)) == .value(number))
    }

    @Test func numberNilIsNull() {
        #expect(FieldValueCoding.json(fromNumber: nil) == .null)
        #expect(FieldValueCoding.number(from: .null) == nil)
        #expect(FieldValueCoding.number(from: .string("3")) == nil)
    }

    @Test func numberParsing() {
        #expect(FieldValueCoding.parseNumber("") == .empty)
        #expect(FieldValueCoding.parseNumber("  ") == .empty)
        #expect(FieldValueCoding.parseNumber("12x") == .invalid)
        #expect(FieldValueCoding.parseNumber("nan") == .invalid)
        #expect(FieldValueCoding.parseNumber("inf") == .invalid)
        #expect(FieldValueCoding.parseNumber(" 4.5 ") == .value(4.5))
    }

    @Test func numberTextDropsTrailingZero() {
        #expect(FieldValueCoding.numberText(60) == "60")
        #expect(FieldValueCoding.numberText(2.5) == "2.5")
    }

    @Test func boolRoundTrip() {
        for flag in [true, false] {
            #expect(FieldValueCoding.bool(from: FieldValueCoding.json(fromBool: flag)) == flag)
        }
        #expect(FieldValueCoding.bool(from: nil) == false)
        #expect(FieldValueCoding.bool(from: .string("true")) == false)
    }

    @Test func stringsRoundTrip() {
        let items = ["a", "b c", ""]
        #expect(FieldValueCoding.strings(from: FieldValueCoding.json(fromStrings: items)) == items)
        #expect(FieldValueCoding.strings(from: .string("solo")) == ["solo"])
        #expect(FieldValueCoding.strings(from: .string("")).isEmpty)
        #expect(FieldValueCoding.strings(from: .array([.string("a"), .number(1)])) == ["a"])
        #expect(FieldValueCoding.deviceIDs(from: .string("hk:1:s")) == ["hk:1:s"])
    }

    @Test func durationRoundTrip() {
        #expect(FieldValueCoding.json(fromDurationText: "30s") == .string("30s"))
        #expect(FieldValueCoding.json(fromDurationText: " 90 ") == .number(90))
        #expect(FieldValueCoding.json(fromDurationText: "") == .null)
        for text in ["30s", "90", "1h30m"] {
            let json = FieldValueCoding.json(fromDurationText: text)
            #expect(FieldValueCoding.json(fromDurationText: FieldValueCoding.durationText(from: json)) == json)
        }
    }
}

@Suite("CapabilityFilter")
struct CapabilityFilterTests {
    @Test func noDevicesOffersStandard() {
        #expect(CapabilityFilter.options(chosen: []) == Capability.standard)
        let readOnly = CapabilityFilter.options(chosen: [], writableOnly: true).filter { !$0.isWritable }
        #expect(readOnly.isEmpty)
    }

    @Test func singleDeviceKeepsOrder() {
        let lamp = device("1", "Lamp", room: nil, capabilities: [.brightness, .onOff, .battery])
        #expect(CapabilityFilter.options(chosen: [lamp]) == [.brightness, .onOff, .battery])
    }

    @Test func intersectsAcrossDevices() {
        let lamp = device("1", "Lamp", room: nil, capabilities: [.onOff, .brightness, .battery])
        let plug = device("2", "Plug", room: nil, capabilities: [.onOff, .powerState, .battery])
        #expect(CapabilityFilter.options(chosen: [lamp, plug]) == [.onOff, .battery])
    }

    @Test func disjointIsEmpty() {
        let lamp = device("1", "Lamp", room: nil, capabilities: [.onOff])
        let sensor = device("2", "Sensor", room: nil, capabilities: [.temperature])
        #expect(CapabilityFilter.options(chosen: [lamp, sensor]).isEmpty)
    }

    @Test func writableOnlyDropsReadOnly() {
        let lamp = device("1", "Lamp", room: nil, capabilities: [.onOff, .battery, .brightness, .temperature])
        #expect(CapabilityFilter.options(chosen: [lamp], writableOnly: true) == [.onOff, .brightness])
    }

    @Test func duplicatesCollapse() {
        let odd = device("1", "Odd", room: nil, capabilities: [.onOff, .onOff])
        #expect(CapabilityFilter.options(chosen: [odd]) == [.onOff])
    }
}

@Suite("DeviceListing")
struct DeviceListingTests {
    let devices = [
        device("1", "Lamp", room: "Living Room"),
        device("2", "Ceiling", room: "Kitchen"),
        device("3", "Sensor", room: nil, type: .sensor),
        device("4", "Floor lamp", room: "Living Room"),
        device("5", "Fan", room: "Bedroom", type: .fan),
    ]

    @Test func groupsByRoomSortedWithNoRoomLast() {
        let groups = DeviceListing.groups(devices: devices)
        #expect(groups.map(\.title) == ["Bedroom", "Kitchen", "Living Room", "No room"])
        #expect(groups[2].devices.map(\.name) == ["Floor lamp", "Lamp"])
    }

    @Test func searchMatchesNameRoomAndType() {
        #expect(DeviceListing.groups(devices: devices, query: "lamp").flatMap(\.devices).count == 2)
        #expect(DeviceListing.groups(devices: devices, query: "KITCHEN").flatMap(\.devices).map(\.name) == ["Ceiling"])
        #expect(DeviceListing.groups(devices: devices, query: "sensor").map(\.title) == ["No room"])
        #expect(DeviceListing.groups(devices: devices, query: "fan").flatMap(\.devices).map(\.name) == ["Fan"])
    }

    @Test func emptyResults() {
        #expect(DeviceListing.groups(devices: devices, query: "zzz").isEmpty)
        #expect(DeviceListing.groups(devices: [], query: "").isEmpty)
    }

    @Test func blankQueryKeepsAll() {
        #expect(DeviceListing.groups(devices: devices, query: "  ").flatMap(\.devices).count == 5)
    }

    @Test func summaryText() {
        #expect(DeviceListing.summary(selection: [], devices: devices) == "Choose a device…")
        #expect(DeviceListing.summary(selection: ["hk:1:s"], devices: devices) == "Lamp")
        #expect(DeviceListing.summary(selection: ["hk:zz:s"], devices: devices) == "No longer in this Home")
        #expect(DeviceListing.summary(selection: ["hk:zz:s"], devices: []) == "Loading devices…")
        #expect(DeviceListing.summary(selection: ["hk:1:s", "hk:2:s"], devices: devices) == "2 devices")
    }
}

@Suite("FieldKind")
struct FieldKindTests {
    let select = FieldKind.select([.init(value: "GET", title: "GET"), .init(value: "post", title: "POST")])

    @Test func optionLookups() {
        #expect(select.title(forValue: "post") == "POST")
        #expect(select.title(forValue: "nope") == nil)
        #expect(select.hasOption(value: "GET"))
        #expect(!select.hasOption(value: "PUT"))
        #expect(FieldKind.text.options.isEmpty)
        #expect(FieldKind.text.title(forValue: "x") == nil)
    }

    @Test func unitAccessor() {
        #expect(FieldKind.number(unit: "s").unit == "s")
        #expect(FieldKind.number(unit: nil).unit == nil)
        #expect(FieldKind.boolean.unit == nil)
    }

    @Test func stackedRowKinds() {
        #expect(FieldKind.json.prefersStackedRow)
        #expect(FieldKind.rules.prefersStackedRow)
        #expect(!FieldKind.duration.prefersStackedRow)
        #expect(!FieldKind.device.prefersStackedRow)
    }

    @Test func optionIdentity() {
        #expect(FieldKind.Option("a").title == "a")
        #expect(FieldKind.Option("a").id == "a")
    }
}

@Suite("ChipsEditing")
struct ChipsEditingTests {
    @Test func addsTrimmed() {
        #expect(ChipsEditing.adding("  x ", to: ["a"]) == ["a", "x"])
    }

    @Test func rejectsBlankAndDuplicate() {
        #expect(ChipsEditing.adding("  ", to: ["a"]) == nil)
        #expect(ChipsEditing.adding("a", to: ["a"]) == nil)
    }
}

@Suite("CopyJSON")
struct CopyJSONTests {
    @Test func prettyPrintsSortedKeys() {
        let text = CopyJSON.prettyString(["b": 1, "a": "x/y"])
        #expect(text.contains("\n"))
        #expect(text.contains("\"x/y\""))
        let aIndex = text.range(of: "\"a\"")?.lowerBound
        let bIndex = text.range(of: "\"b\"")?.lowerBound
        if let aIndex, let bIndex {
            #expect(aIndex < bIndex)
        } else {
            Issue.record("keys missing from output")
        }
    }

    @Test func scalarValues() {
        #expect(CopyJSON.prettyString(.null) == "null")
        #expect(CopyJSON.prettyString(.number(3)) == "3")
    }
}
