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

    static func model(selecting name: String? = nil) -> DevicesModel {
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
                model.selectedID = model.devices.first { $0.name == name }?.id
            }
        }
        return model
    }
}
