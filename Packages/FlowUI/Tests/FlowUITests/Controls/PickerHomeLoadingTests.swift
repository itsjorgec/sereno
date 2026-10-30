import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

/// 7c.7: the Living Room Lamp of a duplicated Device Action read as a raw `homekit:` id with "Some selected
/// devices are not in this Home." The stored config was fine; the inspector's device list had been loaded before
/// HomeKit finished connecting (~8 s after launch) and was never reloaded.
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
        let known = Set([lamp.id.rawValue])
        #expect(ids == [Self.lampID])
        #expect(UnmappedRef.summaryText(selection: ids, devices: [lamp]) == "Lamp")
        #expect(UnmappedRef.messages(selection: ids, known: known).isEmpty)
        #expect(UnmappedRef.missing(selection: ids, known: known).isEmpty)
    }

    @Test func anUnknownIDInDeviceIDsIsReportedOnceTheHomeHasLoaded() {
        let ids = InspectorFieldCoding.deviceIDs(in: ["device_ids": [.string(Self.lampID), "homekit:X:Y"]])
        let known = Set([lamp.id.rawValue])
        #expect(UnmappedRef.messages(selection: ids, known: known) == [UnmappedRef.notInHome])
        #expect(UnmappedRef.missing(selection: ids, known: known) == ["homekit:X:Y"])
    }

    // MARK: - The cause: an empty device list is "not loaded", not "not in this Home"

    @Test func anEmptyDeviceListNeverReportsDevicesAsMissing() {
        let ids = [Self.lampID]
        #expect(UnmappedRef.messages(selection: ids, known: []).isEmpty)
        #expect(UnmappedRef.missing(selection: ids, known: []).isEmpty)
        // An unmapped import ref is still reported: it is never a device id.
        #expect(UnmappedRef.messages(selection: ["$device.lamp"], known: []) == [UnmappedRef.message])
    }

    @Test func theInspectorReloadsDevicesWhenTheHubCountDiffers() {
        #expect(DeviceListing.needsReload(loaded: 0, available: 12))
        #expect(DeviceListing.needsReload(loaded: 12, available: 13))
        #expect(!DeviceListing.needsReload(loaded: 12, available: 12))
        #expect(!DeviceListing.needsReload(loaded: 0, available: 0))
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

    @Test func chipTitlesNameKnownDevicesAndElideTheRest() {
        #expect(UnmappedRef.chipText(for: Self.lampID, devices: [lamp]) == "Lamp")
        #expect(UnmappedRef.chipText(for: "$device.lamp", devices: [lamp]) == "Unmapped: lamp")
        #expect(UnmappedRef.chipText(for: Self.lampID, devices: []).count == MiddleElision.chipLimit)
    }
}
