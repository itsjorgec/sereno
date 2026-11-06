import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

/// 7c.7: the Living Room Lamp of a duplicated Device Action read as a raw `homekit:` id with "Some selected
/// devices are not in this Home." The stored config was fine; the inspector's device list had been loaded before
/// HomeKit finished connecting (~8 s after launch) and was never reloaded
/// (now `InspectorView.reloadKey` includes the hub's device count).
struct PickerHomeLoadingTests {
    static let lampID = "homekit:00000000-0000-4000-8000-0000000000A1:00000000-0000-4000-8000-0000000000B2"

    private let lamp = Device(
        id: DeviceID(
            backend: "homekit",
            accessory: "00000000-0000-4000-8000-0000000000A1",
            service: "00000000-0000-4000-8000-0000000000B2"
        ), backend: "homekit", name: "Lamp", room: "Living Room", type: .light,
        capabilities: [.onOff, .brightness], reachable: true, lastSeen: nil, state: [:]
    )

    // MARK: - Ruled out: the stored config and its decoding

    @Test(arguments: [
        ["device_id": .string(lampID), "capability": "brightness", "value": 100] as [String: JSONValue],
        ["device_ids": [.string(lampID)], "capability": "brightness"],
        ["device_id": .string(lampID), "device_ids": [.string(lampID)], "capability": "on_off"],
    ])
    func aKnownLampResolvesByNameWhateverTheConfigShape(_ config: [String: JSONValue]) {
        let ids = InspectorFieldCoding.deviceIDs(in: config)
        #expect(ids == [Self.lampID])
        let field = DeviceFieldDisplay.make(selection: ids, devices: [lamp])
        #expect(field.title == "Lamp")
        #expect(field.line == nil)
    }

    @Test func anUnknownIDInDeviceIDsIsReportedOnceTheHomeHasLoaded() {
        let ids = InspectorFieldCoding.deviceIDs(in: ["device_ids": [.string(Self.lampID), "homekit:X:Y"]])
        let field = DeviceFieldDisplay.make(selection: ids, devices: [lamp])
        #expect(field.line?.text == DeviceFieldText.goneCountLine(1))
        #expect(field.chips.map(\.text) == ["Lamp", DeviceFieldText.noLongerInHome])
    }

    // MARK: - The cause: an empty device list is "not loaded", not "not in this Home"

    @Test func anEmptyDeviceListNeverReportsDevicesAsMissing() {
        let single = DeviceFieldDisplay.make(selection: [Self.lampID], devices: [])
        #expect(single.title == DeviceFieldText.loading && single.line == nil)
        let several = DeviceFieldDisplay.make(selection: [Self.lampID, "homekit:X:Y"], devices: [])
        #expect(several.line == nil && several.chips.isEmpty)
        // An unmapped import ref is still reported: it is never a device id.
        #expect(DeviceFieldDisplay.make(selection: ["$device.lamp"], devices: []).line?.text
            == DeviceFieldText.importLine(ref: "lamp"))
    }

    // MARK: - D-54: raw ids are middle-elided before they reach a chip

    @Test func longTextIsElidedInTheMiddle() {
        let elided = MiddleElision.text(Self.lampID, limit: 32)
        #expect(elided.count == 32)
        #expect(elided.hasPrefix("homekit:00000000"))
        #expect(elided.hasSuffix("0000000B2"))
        #expect(elided.contains("\u{2026}"))
    }

    @Test func shortTextIsKept() {
        #expect(MiddleElision.text("Lamp", limit: 32) == "Lamp")
        #expect(MiddleElision.text(String(repeating: "a", count: 32), limit: 32).count == 32)
        #expect(MiddleElision.text("abcdef", limit: 1) == "\u{2026}")
        #expect(MiddleElision.text("abcdef", limit: 0) == "")
    }

    @Test func chipTitlesNameKnownDevicesAndNeverShowAnID() {
        let field = DeviceFieldDisplay.make(selection: [Self.lampID, "$device.lamp", "homekit:X:Y"], devices: [lamp])
        #expect(field.chips.map(\.text) == ["Lamp", "Choose a device \u{00B7} lamp", "No longer in this Home"])
    }
}
