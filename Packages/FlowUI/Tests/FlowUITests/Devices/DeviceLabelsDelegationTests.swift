import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

/// `DeviceLabels` and `DeviceValueFormatter` are thin wrappers over DeviceKit (D-43, D-44).
struct DeviceLabelsDelegationTests {
    @Test(arguments: Capability.standard + [.custom("23b88013-0000-0000-0000-000000000000")])
    func namesComeFromDeviceKit(_ capability: Capability) {
        #expect(DeviceLabels.name(of: capability) == capability.displayName)
    }

    @Test func vendorCharacteristicName() {
        #expect(DeviceLabels.name(of: .custom("23b88013-0000")) == "Vendor characteristic · 23B88013")
        #expect(DeviceLabels.name(of: .onOff) == "On / off")
        #expect(DeviceLabels.name(of: .co2) == "CO₂")
    }

    @Test(arguments: [
        (Capability.onOff, JSONValue.bool(false)), (.brightness, .number(72)), (.lock, .string("jammed")),
        (.colorHSB, .object(["h": 1])), (.custom("x"), .array([1])), (.battery, .null),
    ])
    func valuesComeFromDeviceKit(capability: Capability, value: JSONValue) {
        #expect(DeviceValueFormatter.format(value, for: capability) == CapabilityValueFormatter.text(
            value,
            for: capability
        ))
    }

    @Test func placeholderAndNumberText() {
        #expect(DeviceValueFormatter.placeholder == CapabilityValueFormatter.placeholder)
        #expect(DeviceValueFormatter.numberText(21.34) == "21.3")
    }
}
