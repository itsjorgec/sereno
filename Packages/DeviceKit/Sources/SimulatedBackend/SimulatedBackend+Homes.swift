import DeviceKit
import FlowEngine
import Foundation

// Two invented homes for the simulator and tests (ADR 0041 §1): "Home A" (primary) and "Beach House", each with a
// "Living Room Lamp", so every per-home rule (pickers, `"any"`, Send to Flow, same-named devices) is testable under
// `swift test`. All names and ids here are invented.

public extension SimulatedBackend {
    /// "Home A", the primary home.
    static let homeA = HomeInfo(
        id: HomeID("0A000000-0000-4000-8000-00000000000A"), name: "Home A", isPrimary: true, isAdministrator: true
    )
    /// "Beach House", a home shared with the user (not an administrator).
    static let beachHouse = HomeInfo(
        id: HomeID("0B000000-0000-4000-8000-00000000000B"), name: "Beach House", isPrimary: false,
        isAdministrator: false
    )

    /// The two sample homes, primary first.
    static let sampleHomes = [homeA, beachHouse]

    /// The sample devices: per home a "Living Room Lamp" (same name in both), a motion sensor and a temperature
    /// sensor; ids are `<backend>:<accessory>:<service>` with invented UUIDs.
    static func twoHomeDevices(backend: String = SimulatedBackend.defaultID) -> [Device] {
        let samples: [HomeSample] = [
            HomeSample("A1000000", "Living Room Lamp", "Living Room", .light, homeA, [.onOff: false, .brightness: 60]),
            HomeSample("A2000000", "Hallway Motion", "Hallway", .sensor, homeA, [.motion: false]),
            HomeSample("A3000000", "Office Thermometer", "Office", .sensor, homeA, [.temperature: 21]),
            HomeSample(
                "B1000000",
                "Living Room Lamp",
                "Living Room",
                .light,
                beachHouse,
                [.onOff: false, .brightness: 40]
            ),
            HomeSample("B2000000", "Deck Motion", "Deck", .sensor, beachHouse, [.motion: false]),
            HomeSample("B3000000", "Porch Thermometer", "Porch", .sensor, beachHouse, [.temperature: 26]),
        ]
        return samples.map { sample in
            Device(
                id: DeviceID(
                    backend: backend,
                    accessory: "\(sample.accessory)-0000-4000-8000-000000000001",
                    service: "\(sample.accessory)-0000-4000-8000-000000000002"
                ),
                backend: backend,
                name: sample.name,
                room: sample.room,
                type: sample.type,
                capabilities: sample.state.keys.sorted { $0.stringValue < $1.stringValue },
                reachable: true,
                lastSeen: nil,
                state: Dictionary(uniqueKeysWithValues: sample.state.map { ($0.key.stringValue, $0.value) }),
                home: sample.home.ref
            )
        }
    }

    /// A backend with the two sample homes and their devices.
    static func twoHomes(id: String = SimulatedBackend.defaultID) -> SimulatedBackend {
        SimulatedBackend(id: id, devices: twoHomeDevices(backend: id), homes: sampleHomes)
    }
}

/// One invented sample device of ``SimulatedBackend/twoHomeDevices(backend:)``.
private struct HomeSample {
    let accessory: String
    let name: String
    let room: String
    let type: DeviceType
    let home: HomeInfo
    let state: [Capability: JSONValue]

    init(
        _ accessory: String, _ name: String, _ room: String, _ type: DeviceType, _ home: HomeInfo,
        _ state: [Capability: JSONValue]
    ) {
        self.accessory = accessory
        self.name = name
        self.room = room
        self.type = type
        self.home = home
        self.state = state
    }
}
