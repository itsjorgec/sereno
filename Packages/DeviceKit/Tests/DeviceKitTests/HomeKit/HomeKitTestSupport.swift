import DeviceKit
import FlowEngine

/// Builders for HomeKit snapshot values (ADR 0025 §1 tests).
enum HAP {
    typealias Char = HAPCharacteristic

    static func char(
        _ type: String,
        _ value: JSONValue = 0,
        metadata: HAPMetadata? = nil,
        readable: Bool = true,
        writable: Bool = false,
        notifies: Bool = true,
        name: String? = nil
    ) -> HAPCharacteristicSnapshot {
        HAPCharacteristicSnapshot(
            typeUUID: type,
            value: value,
            metadata: metadata,
            isReadable: readable,
            isWritable: writable,
            supportsNotification: notifies,
            name: name
        )
    }

    static func service(
        _ uuid: String,
        _ type: String,
        name: String? = nil,
        _ characteristics: [HAPCharacteristicSnapshot]
    ) -> HAPServiceSnapshot {
        HAPServiceSnapshot(uuid: uuid, typeUUID: type, name: name, isPrimary: false, characteristics: characteristics)
    }

    static func accessory(
        _ uuid: String = "ACC-1",
        name: String = "Hallway",
        room: String? = "Hall",
        reachable: Bool = true,
        _ services: [HAPServiceSnapshot]
    ) -> HAPAccessorySnapshot {
        HAPAccessorySnapshot(uuid: uuid, name: name, room: room, isReachable: reachable, services: services)
    }

    static func accessory(_ services: [HAPServiceSnapshot]) -> HAPAccessorySnapshot {
        accessory("ACC-1", services)
    }

    static let information = service("SVC-INFO", HAPService.accessoryInformation, [
        char(Char.name, "Hallway"), char("00000020-0000-1000-8000-0026BB765291", "Acme"), char(Char.identify, .null),
    ])

    static func lamp(
        _ uuid: String = "LAMP",
        reachable: Bool = true,
        brightness: JSONValue = 60
    ) -> HAPAccessorySnapshot {
        accessory(uuid, name: "Lamp", room: "Living Room", reachable: reachable, [
            information,
            service("SVC-LIGHT", HAPService.light, name: "Lamp", [
                char(Char.on, true, writable: true),
                char(Char.brightness, brightness, metadata: HAPMetadata(minValue: 0, maxValue: 100), writable: true),
                char(Char.colorTemperature, 370, metadata: HAPMetadata(minValue: 153, maxValue: 454), writable: true),
            ]),
        ])
    }
}
