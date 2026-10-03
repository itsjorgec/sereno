import DeviceKit
import FlowEngine
import Testing

@Suite("Capability names and value text (D-43, D-44)")
struct CapabilityDisplayTests {
    @Test func standardNamesAreNonEmptyAndDistinct() {
        let names = Capability.standard.map(\.displayName)
        #expect(names.allSatisfy { !$0.isEmpty })
        #expect(Set(names).count == Capability.standard.count)
    }

    @Test(arguments: [
        (Capability.onOff, "On / off"), (.brightness, "Brightness"), (.colorTemperature, "Color temperature"),
        (.colorHSB, "Color"), (.co2, "CO₂"), (.lightLevel, "Light level"), (.powerState, "Power state"),
    ])
    func names(capability: Capability, expected: String) {
        #expect(capability.displayName == expected)
    }

    @Test func vendorCharacteristicsReadAsVendorWithShortID() {
        let vendor = Capability.custom("23b88013-1f2a-4c5d-9e00-000000000000")
        #expect(vendor.displayName == "Vendor characteristic · 23B88013")
        #expect(Capability.custom("ab").displayName == "Vendor characteristic · AB")
        #expect(vendor.isVendor)
        #expect(Capability.standard.allSatisfy { !$0.isVendor })
    }

    @Test(arguments: [
        (Capability.onOff, JSONValue.bool(true), "On"),
        (.onOff, .bool(false), "Off"),
        (.motion, .bool(true), "Motion"),
        (.motion, .bool(false), "Clear"),
        (.occupancy, .bool(true), "Occupied"),
        (.occupancy, .bool(false), "Vacant"),
        (.leak, .bool(true), "Leak"),
        (.leak, .bool(false), "Dry"),
        (.smoke, .bool(true), "Smoke"),
        (.smoke, .bool(false), "Clear"),
        (.brightness, .number(72), "72%"),
        (.temperature, .number(21.34), "21.3 °C"),
        (.temperature, .number(20), "20 °C"),
        (.colorTemperature, .number(2700), "2700 K"),
        (.co2, .number(612), "612 ppm"),
        (.lock, .string("secured"), "Secured"),
        (.contact, .string("open"), "Open"),
        (.button, .string("single_press"), "Single_press"),
        (.colorHSB, .object(["h": 210, "s": 80, "b": 100]), "H 210 · S 80 · B 100"),
        (.custom("x"), .string("raw"), "raw"),
        (.custom("x"), .number(1.25), "1.3"),
        (.custom("x"), .bool(true), "true"),
        (.custom("x"), .array([1, 2]), "[1,2]"),
        (.battery, .null, "—"),
    ])
    func formatsByValueKind(capability: Capability, value: JSONValue, expected: String) {
        #expect(CapabilityValueFormatter.text(value, for: capability) == expected)
    }

    @Test func valuesThatDoNotFitTheKindFallBackToPlainText() {
        #expect(CapabilityValueFormatter.text("yes", for: .onOff) == "yes")
        #expect(CapabilityValueFormatter.text("high", for: .brightness) == "high")
        #expect(CapabilityValueFormatter.text(.bool(true), for: .battery) == "true")
        #expect(CapabilityValueFormatter.text(.object(["x": 1]), for: .colorHSB) == #"{"x":1}"#)
        #expect(CapabilityValueFormatter.text("pink", for: .colorHSB) == "pink")
    }

    @Test func placeholder() {
        #expect(CapabilityValueFormatter.placeholder == "—")
    }

    @Test func numberText() {
        #expect(CapabilityValueFormatter.numberText(72) == "72")
        #expect(CapabilityValueFormatter.numberText(21.34) == "21.3")
        #expect(CapabilityValueFormatter.numberText(-0.04) == "0")
        #expect(CapabilityValueFormatter.numberText(9.96) == "10")
    }
}
