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

    @Test func everyStandardCapabilityHasOneGlyph() {
        for capability in Capability.standard where capability != .colorHSB {
            #expect(DeviceLabels.symbol(for: capability) != nil, "\(capability)")
        }
        #expect(DeviceLabels.symbol(for: .colorHSB) == nil)
        #expect(DeviceLabels.symbol(for: .custom("x")) == nil)
    }

    @Test(arguments: [
        (JSONValue.number(100), "battery.100percent"), (.number(58), "battery.50percent"),
        (.number(28), "battery.25percent"), (.number(5), "battery.0percent"), (.null, "battery.0percent"),
        (.number(140), "battery.100percent"),
    ])
    func batteryGlyphFollowsTheLevel(level: JSONValue, symbol: String) {
        #expect(DeviceLabels.symbol(for: .battery, value: level) == symbol)
    }

    @Test func relativeTime() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(DeviceValueFormatter.relative(nil, now: now) == "—")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-10), now: now) == "just now")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-300), now: now) == "5 min ago")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-7200), now: now) == "2 h ago")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-172_800), now: now) == "2 d ago")
    }

    @Test func lastSeenSaysUnreachableInWords() {
        let now = Date(timeIntervalSince1970: 1000 + 172_800)
        #expect(DeviceValueFormatter.lastSeen(of: DeviceFixtures.motion, now: Date(timeIntervalSince1970: 2300))
            == "5 min ago")
        #expect(DeviceValueFormatter.lastSeen(of: DeviceFixtures.lock, now: now) == "—")
        // Bedroom Climate is unreachable, last seen at 500.
        #expect(DeviceValueFormatter.lastSeen(of: DeviceFixtures.climate, now: now) == "Unreachable · 2 d ago")
        #expect(DeviceValueFormatter.lastSeen(of: DeviceFixtures.climate, now: now, short: true)
            == "Unreachable · 2 d")
        var never = DeviceFixtures.climate
        never.lastSeen = nil
        #expect(DeviceValueFormatter.lastSeen(of: never, now: now) == "Unreachable")
        #expect(DeviceValueFormatter.lastSeen(
            of: DeviceFixtures.climate,
            now: Date(timeIntervalSince1970: 510),
            short: true
        ) == "Unreachable · just now")
    }

    @Test func typeNamesAreReadable() {
        #expect(DeviceLabels.typeName(.garageDoor) == "Garage door")
        #expect(DeviceLabels.typeName(.light) == "Light")
    }
}
