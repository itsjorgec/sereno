import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

struct DeviceFormattingTests {
    @Test(arguments: [
        (Capability.onOff, JSONValue.bool(true), "On"),
        (.onOff, .bool(false), "Off"),
        (.motion, .bool(true), "Motion"),
        (.brightness, .number(72), "72%"),
        (.temperature, .number(21.34), "21.3 °C"),
        (.temperature, .number(20), "20 °C"),
        (.colorTemperature, .number(2700), "2700 K"),
        (.co2, .number(612), "612 ppm"),
        (.lock, .string("secured"), "Secured"),
        (.contact, .string("open"), "Open"),
        (.colorHSB, .object(["h": 210, "s": 80, "b": 100]), "H 210 · S 80 · B 100"),
        (.custom("x"), .string("raw"), "raw"),
        (.battery, .null, "—"),
    ])
    func formatsByValueKind(capability: Capability, value: JSONValue, expected: String) {
        #expect(DeviceValueFormatter.format(value, for: capability) == expected)
    }

    @Test func lightSummaryJoinsPowerAndBrightness() {
        #expect(DeviceValueFormatter.summary(of: DeviceFixtures.lamp) == "On · 60%")
        var off = DeviceFixtures.lamp
        off.state["on_off"] = false
        #expect(DeviceValueFormatter.summary(of: off) == "Off")
    }

    @Test func summaryPicksTheMostInformativeCapability() {
        #expect(DeviceValueFormatter.summary(of: DeviceFixtures.motion) == "Clear")
        #expect(DeviceValueFormatter.summary(of: DeviceFixtures.climate) == "21.3 °C")
        #expect(DeviceValueFormatter.summary(of: DeviceFixtures.lock) == "Secured")
        var empty = DeviceFixtures.lamp
        empty.state = [:]
        #expect(DeviceValueFormatter.summary(of: empty) == "—")
    }

    @Test func relativeTime() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(DeviceValueFormatter.relative(nil, now: now) == "—")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-10), now: now) == "just now")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-300), now: now) == "5 min ago")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-7200), now: now) == "2 h ago")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-172_800), now: now) == "2 d ago")
    }

    @Test func typeNamesAreReadable() {
        #expect(DeviceLabels.typeName(.garageDoor) == "Garage door")
        #expect(DeviceLabels.typeName(.light) == "Light")
    }
}
