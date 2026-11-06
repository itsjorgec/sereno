// DevicesPreviewSupport — `Fixtures/devices.json` through `SimulatedBackend` for the Devices #Previews (never used
// by the app).

import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend

@MainActor
enum DevicesPreview {
    /// The repository's `Fixtures/devices.json`, found relative to this file; a small inline set when it is not
    /// reachable (previews in a copied checkout).
    static func backend() -> SimulatedBackend {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Fixtures/devices.json")
        if let data = try? Data(contentsOf: url),
           let backend = try? SimulatedBackend(id: DeviceKit.homeKitBackendID, snapshotData: data)
        {
            return backend
        }
        return SimulatedBackend(id: DeviceKit.homeKitBackendID, devices: [fallbackLamp])
    }

    static let fallbackLamp = Device(
        id: DeviceID(backend: DeviceKit.homeKitBackendID, accessory: "A", service: "S"),
        backend: DeviceKit.homeKitBackendID, name: "Living Room Lamp", room: "Living Room", type: .light,
        capabilities: [.onOff, .brightness, .colorTemperature], reachable: true, lastSeen: Date(),
        state: ["on_off": true, "brightness": 60, "color_temperature": 2700]
    )

    static func model(opening name: String? = nil) -> DevicesModel {
        let backend = backend()
        let model = DevicesModel(hubProvider: {
            let hub = DeviceHub()
            await hub.register(backend)
            await hub.connectAll()
            return hub
        })
        model.start()
        if let name {
            Task {
                await model.waitUntilLoaded()
                if let id = model.devices.first(where: { $0.name == name })?.id {
                    model.open(id)
                }
            }
        }
        return model
    }

    // MARK: Device page (mockup 05 "Chosen design")

    private static func id(_ n: Int) -> DeviceID {
        DeviceID(backend: DeviceKit.homeKitBackendID, accessory: "P\(n)", service: "S\(n)")
    }

    /// Four Controls and one Other characteristic.
    static let diningLights = Device(
        id: id(1), backend: DeviceKit.homeKitBackendID, name: "Dining Lights", room: "Dining Room", type: .light,
        capabilities: [.onOff, .brightness, .colorTemperature, .colorHSB, .custom("E863F10D")], reachable: true,
        lastSeen: Date(),
        state: [
            "on_off": true, "brightness": 75, "color_temperature": 2700, "color_hsb": ["h": 30, "s": 20, "b": 100],
            "custom(E863F10D)": 0.4,
        ],
        hardware: Device.Hardware(manufacturer: "Signify", model: "Hue White and Color A19", firmware: "1.116.3")
    )
    /// Nothing standard: three Other characteristics, one named; a manufacturer and model but no firmware.
    static let aqaraHub = Device(
        id: id(2), backend: DeviceKit.homeKitBackendID, name: "Aqara Hub", room: "Living Room", type: .unknown,
        capabilities: [.custom("9715BF53-AB63"), .custom("66"), .custom("00000220")], reachable: true,
        lastSeen: Date().addingTimeInterval(-600),
        state: ["custom(9715BF53-AB63)": "lumi.gateway.agl001", "custom(66)": 3, "custom(00000220)": 50],
        capabilityNames: ["custom(66)": "Volume"],
        hardware: Device.Hardware(manufacturer: "Aqara", model: "Hub M2")
    )
    /// Controls and Readings together; no hardware facts, so Details has no Manufacturer, Model or Firmware.
    static let backDoor = Device(
        id: id(3), backend: DeviceKit.homeKitBackendID, name: "Back Door", room: "Kitchen", type: .lock,
        capabilities: [.lock, .battery], reachable: true, lastSeen: Date().addingTimeInterval(-600),
        state: ["lock": "secured", "battery": 28]
    )
    /// Unreachable for two days.
    static let ceilingFan = Device(
        id: id(4), backend: DeviceKit.homeKitBackendID, name: "Ceiling Fan", room: "Office", type: .fan,
        capabilities: [.onOff], reachable: false, lastSeen: Date().addingTimeInterval(-2 * 86400),
        state: ["on_off": false]
    )

    static let pageDevices = [diningLights, aqaraHub, backDoor, ceilingFan]

    /// A model over `pageDevices` with `device`'s page open.
    static func pageModel(opening device: Device) -> DevicesModel {
        let backend = SimulatedBackend(id: DeviceKit.homeKitBackendID, devices: pageDevices)
        let model = DevicesModel(hubProvider: {
            let hub = DeviceHub()
            await hub.register(backend)
            await hub.connectAll()
            return hub
        })
        model.start()
        Task {
            await model.waitUntilLoaded()
            model.open(device.id)
        }
        return model
    }

    /// "Evening motion lights" sets the light; "Away mode" (off) sets the light and the lock.
    static func pageUses(for device: Device) -> [DeviceFlowUse] {
        var uses: [DeviceFlowUse] = []
        if device.id == diningLights.id || device.id == ceilingFan.id {
            uses.append(DeviceFlowUse(
                flowID: FlowID(), name: "Evening motion lights", enabled: true,
                sets: device.id == diningLights.id ? [.onOff, .brightness] : [.onOff]
            ))
        }
        if device.id == diningLights.id || device.id == backDoor.id {
            uses.append(DeviceFlowUse(
                flowID: FlowID(), name: "Away mode", enabled: false,
                sets: device.id == backDoor.id ? [.lock] : [.onOff]
            ))
        }
        return uses
    }
}
