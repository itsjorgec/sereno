import DeviceKit
import Testing

@Suite("Capability")
struct CapabilityTests {
    @Test(arguments: Capability.standard)
    func standardCapabilitiesRoundTripThroughString(_ capability: Capability) {
        #expect(Capability(string: capability.stringValue) == capability)
    }

    @Test func customCapabilityRoundTripsThroughString() {
        let custom = Capability.custom("000000CA-0000-1000-8000-0026BB765291")
        #expect(custom.stringValue == "custom(000000CA-0000-1000-8000-0026BB765291)")
        #expect(Capability(string: custom.stringValue) == custom)
    }

    @Test func unknownStringFailsToParse() {
        #expect(Capability(string: "not_a_capability") == nil)
    }

    @Test func valueKindSpotChecks() {
        #expect(Capability.brightness.valueKind == .number(unit: "%", min: 0, max: 100))
        #expect(Capability.colorHSB.valueKind == .object)
        #expect(Capability.button.valueKind == .event)
        #expect(Capability.custom("x").valueKind == .any)
        #expect(Capability.lock.valueKind == .enumeration(["secured", "unsecured", "jammed", "unknown"]))
        #expect(Capability.contact.valueKind == .enumeration(["open", "closed"]))
    }

    @Test func validateBrightness() {
        #expect(Capability.brightness.validate(60))
        #expect(!Capability.brightness.validate(101))
        #expect(!Capability.brightness.validate("60"))
    }

    @Test func validateLock() {
        #expect(Capability.lock.validate("secured"))
        #expect(!Capability.lock.validate("open"))
    }

    @Test func validateCustomAcceptsAnything() {
        let custom = Capability.custom("x")
        #expect(custom.validate("hello"))
        #expect(custom.validate(42))
        #expect(custom.validate(true))
        #expect(custom.validate(.object(["a": 1])))
        #expect(custom.validate(.null))
    }

    /// D-31 (DESIGN.md §10): exactly six writable capabilities.
    @Test func writableSetMatchesD31() {
        let writable: Set<Capability> = [.onOff, .brightness, .colorTemperature, .colorHSB, .lock, .targetPosition]
        for capability in Capability.standard {
            #expect(capability.isWritable == writable.contains(capability))
        }
        #expect(!Capability.custom("x").isWritable)
        #expect(writable.count == 6)
    }
}
