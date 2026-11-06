import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

/// Details on the device page: Manufacturer, Model and Firmware where the backend reported them, in that order,
/// with no row for a missing part; a firmware update reaches the open page.
@MainActor
struct DevicePageHardwareTests {
    private func device(_ hardware: Device.Hardware?) -> Device {
        var device = DeviceFixtures.lamp
        device.hardware = hardware
        return device
    }

    @Test func rowsFollowManufacturerModelFirmwareOrder() {
        let rows = DevicePageLayout.hardwareRows(of: device(Device.Hardware(
            manufacturer: "Nanoleaf", model: "Essentials A19", firmware: "3.5.10"
        )))
        #expect(rows.map(\.title) == ["Manufacturer", "Model", "Firmware"])
        #expect(rows.map(\.value) == ["Nanoleaf", "Essentials A19", "3.5.10"])
        #expect(rows.first?.accessibilityLabel == "Manufacturer, Nanoleaf")
    }

    @Test func aMissingPartHasNoRow() {
        let rows = DevicePageLayout.hardwareRows(of: device(Device.Hardware(manufacturer: "Aqara", firmware: " ")))
        #expect(rows.map(\.title) == ["Manufacturer"])
        #expect(DevicePageLayout.hardwareRows(of: device(nil)).isEmpty)
        #expect(!DevicePageLayout.hardwareRows(of: device(nil)).contains { $0.value.contains("Unknown") })
    }

    @Test func copyAccessoryDetailsLeavesHardwareOut() {
        var hub = DeviceFixtures.hub
        hub.hardware = Device.Hardware(manufacturer: "Aqara", model: "Hub M2", firmware: "4.1.3")
        let details = DevicePageLayout.accessoryDetails(of: hub)
        #expect(!details.contains("Aqara Hub M2") && !details.contains("4.1.3"))
    }

    @Test func aFirmwareUpdateReachesTheOpenPageAndKeepsItsState() async {
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "homekit", devices: DeviceFixtures.all))
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub },
            defaults: UserDefaults(suiteName: "device-hardware-\(UUID().uuidString)") ?? UserDefaults(),
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        model.open(DeviceFixtures.lamp.id)
        #expect(model.openedDevice?.hardware == nil)

        let updated = device(Device.Hardware(manufacturer: "Nanoleaf", firmware: "3.6.0"))
        model.handle(.deviceAdded(updated))
        #expect(model.openedID == DeviceFixtures.lamp.id && model.notice == nil)
        #expect(model.openedDevice?.hardware?.firmware == "3.6.0")
        #expect(model.openedDevice?.state == DeviceFixtures.lamp.state)
        #expect(model.devices.count == DeviceFixtures.all.count)
    }
}
