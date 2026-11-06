// AnyDevicePickerTests — the Device Event picker's "Any device" row and the capability union it unlocks
// (ADR 0032 §2, D-43, D-47).

import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Inspector — Any device picker (ADR 0032 §2)")
struct AnyDevicePickerTests {
    private let lamp = Device(
        id: DeviceID(backend: "hk", accessory: "1", service: "a"), backend: "hk", name: "Lamp", room: "Living Room",
        type: .light, capabilities: [.onOff, .brightness], reachable: true, lastSeen: nil, state: [:]
    )
    private let bath = Device(
        id: DeviceID(backend: "hk", accessory: "2", service: "a"), backend: "hk", name: "Bath sensor",
        room: "Bathroom", type: .sensor, capabilities: [.humidity, .temperature], reachable: true, lastSeen: nil,
        state: [:]
    )

    @Test("the row stores the engine's sentinel and reads \"Any device\" (D-47 sentence case)")
    func rowValueAndTitle() {
        #expect(AnyDeviceChoice.value == DeviceEventConfig.anyDevice)
        #expect(AnyDeviceChoice.value == "any")
        #expect(AnyDeviceChoice.title == "Any device")
    }

    @Test("the row is offered first with no query and stays while the query matches its title")
    func rowOffered() {
        #expect(AnyDeviceChoice.isOffered(query: ""))
        #expect(AnyDeviceChoice.isOffered(query: "  "))
        #expect(AnyDeviceChoice.isOffered(query: "any"))
        #expect(AnyDeviceChoice.isOffered(query: "Any dev"))
        #expect(!AnyDeviceChoice.isOffered(query: "lamp"))
    }

    @Test("choosing it replaces a device; choosing a device replaces it (single select)")
    func choosing() {
        let any = UnmappedRef.choosing("any", in: [lamp.id.rawValue], allowsMultiple: false)
        #expect(any.selection == ["any"])
        #expect(any.dismiss)
        #expect(UnmappedRef.choosing(lamp.id.rawValue, in: ["any"], allowsMultiple: false).selection
            == [lamp.id.rawValue])
        #expect(UnmappedRef.choosing("any", in: [], allowsMultiple: false).selection == ["any"])
    }

    @Test("the field reads \"Any device\" only where the row is offered, never the raw value")
    func summary() {
        let devices = [lamp, bath]
        func title(_ selection: [String], allowsAny: Bool = true) -> String {
            DeviceFieldDisplay.make(selection: selection, devices: devices, allowsAny: allowsAny).title
        }
        #expect(title(["any"]) == "Any device")
        #expect(title([lamp.id.rawValue]) == "Lamp")
        #expect(title([]) == "Choose a device\u{2026}")
        #expect(title(["any"], allowsAny: false) == DeviceFieldText.unnamedGone, "never the raw value")
    }

    @Test("\"any\" is never flagged as not in this Home (D-43)")
    func notFlaggedMissing() {
        let any = DeviceFieldDisplay.make(selection: ["any"], devices: [lamp, bath], allowsAny: true)
        #expect(any.line == nil && any.tone == .normal)
        let loading = DeviceFieldDisplay.make(selection: ["any"], devices: [], allowsAny: true)
        #expect(loading.line == nil, "the Home has not loaded yet")
        let elsewhere = DeviceFieldDisplay.make(selection: ["any"], devices: [lamp], allowsAny: false)
        #expect(elsewhere.line?.text == DeviceFieldText.goneLine, "Device Action has no row")
    }

    @Test("with \"any\" the capability popup offers the union across every device, so Humidity is there")
    func capabilityUnion() {
        let devices = [lamp, bath]
        let union = AnyDeviceChoice.capabilityOptions(selection: ["any"], devices: devices)
        #expect(union == [.onOff, .brightness, .humidity, .temperature])
        #expect(CapabilityListing.make(scope: .any(devices), mode: .trigger).rows.map(\.name).contains("Humidity"))
        #expect(AnyDeviceChoice.capabilityOptions(selection: ["any"], devices: devices, writableOnly: true)
            == [.onOff, .brightness])
        #expect(AnyDeviceChoice.capabilityOptions(selection: ["any"], devices: []) == Capability.standard)
        #expect(AnyDeviceChoice.capabilityOptions(selection: [lamp.id.rawValue], devices: devices)
            == [.onOff, .brightness])
        #expect(AnyDeviceChoice.capabilityOptions(selection: [], devices: devices) == Capability.standard)
    }
}
