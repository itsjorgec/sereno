import DeviceKit
import FlowEngine
import Foundation

enum DeviceFixtures {
    static func id(_ n: Int) -> DeviceID {
        DeviceID(backend: "homekit", accessory: "A\(n)", service: "S\(n)")
    }

    static let lamp = Device(
        id: id(1), backend: "homekit", name: "Living Room Lamp", room: "Living Room", type: .light,
        capabilities: [.onOff, .brightness, .colorTemperature], reachable: true,
        lastSeen: Date(timeIntervalSince1970: 1000),
        state: ["on_off": true, "brightness": 60, "color_temperature": 2700]
    )
    static let motion = Device(
        id: id(2), backend: "homekit", name: "Hall Motion", room: "Hallway", type: .sensor,
        capabilities: [.motion, .battery], reachable: true, lastSeen: Date(timeIntervalSince1970: 2000),
        state: ["motion": false, "battery": 87]
    )
    static let climate = Device(
        id: id(3), backend: "homekit", name: "Bedroom Climate", room: "Bedroom", type: .sensor,
        capabilities: [.temperature, .humidity, .custom("vendor.x")], reachable: false,
        lastSeen: Date(timeIntervalSince1970: 500), state: ["temperature": 21.34, "humidity": 40]
    )
    static let lock = Device(
        id: id(4), backend: "homekit", name: "Front Door", room: nil, type: .lock,
        capabilities: [.lock], reachable: true, lastSeen: nil, state: ["lock": "secured"]
    )
    static let all = [lamp, motion, climate, lock]
    /// A fan whose speed takes 0 / 25 / 50 / 75 / 100 (the owner's fans, 2026-11-07).
    static let fan = Device(
        id: id(6), backend: "homekit", name: "Bedroom Fan", room: "Bedroom", type: .fan,
        capabilities: [.onOff, .fanSpeed], reachable: true, lastSeen: nil, state: ["on_off": true, "fan_speed": 50],
        capabilityRanges: [.fanSpeed: CapabilityRange(min: 0, max: 100, step: 25)]
    )
    /// A hub service with nothing standard (D-84): type unknown, one characteristic HomeKit names.
    static let hub = Device(
        id: id(5), backend: "homekit", name: "Aqara Hub", room: "Living Room", type: .unknown,
        capabilities: [.custom("66"), .custom("9715BF53")], reachable: true, lastSeen: Date(timeIntervalSince1970: 900),
        state: ["custom(66)": 3, "custom(9715BF53)": "lumi.gateway.agl001"],
        capabilityNames: ["custom(66)": "Security System Current State"]
    )

    // MARK: Custom capability aliases (ADR 0037, D-132)

    /// The two Eve customs of `Fixtures/devices.json`'s TV Plug: consumption (no HomeKit name) and total consumption
    /// (HomeKit names it "Total Consumption").
    static let consumptionID = "E863F10D-079E-48FF-8F27-9C2605A29F52"
    static let totalID = "E863F10C-079E-48FF-8F27-9C2605A29F52"
    /// A vendor temperature reading that a treated alias makes `temperature`.
    static let ambientID = "2D94F6A1-7E30-4B58-A2C9-81F0E5D3B746"

    /// The TV Plug as `Fixtures/devices.json` has it, before any alias.
    static let tvPlug = Device(
        id: id(7), backend: "homekit", name: "TV Plug", room: "Living Room", type: .outlet,
        capabilities: [.onOff, .powerState, .custom(consumptionID), .custom(totalID)], reachable: true,
        lastSeen: nil,
        state: ["on_off": true, "power_state": "on", "custom(\(consumptionID))": 42.6, "custom(\(totalID))": 12.84],
        capabilityNames: ["custom(\(totalID))": "Total Consumption"]
    )

    /// A sensor with a battery and one vendor temperature characteristic HomeKit calls "Temp".
    static let ambientSensor = Device(
        id: id(8), backend: "homekit", name: "Garage Sensor", room: "Garage", type: .sensor,
        capabilities: [.battery, .custom(ambientID)], reachable: true, lastSeen: nil,
        state: ["battery": 86, "custom(\(ambientID))": 21.4], capabilityNames: ["custom(\(ambientID))": "Temp"]
    )

    static let consumption = CapabilityAlias(
        characteristic: consumptionID, name: "Consumption", unit: "W", kind: .number(min: 0, max: 3680, step: 0.1)
    )
    static let ambient = CapabilityAlias(
        characteristic: ambientID, name: "Ambient temp", unit: "°C", kind: .number(min: nil, max: nil, step: nil),
        treatAs: .temperature
    )
    static let hiddenTotal = CapabilityAlias(
        characteristic: totalID, name: "Total energy", unit: "kWh", kind: .number(min: nil, max: nil, step: nil),
        hidden: true
    )

    /// `device` as the hub hands it out with `aliases` installed (CA.4 does this in the app).
    static func aliased(_ device: Device, _ aliases: [CapabilityAlias]) -> Device {
        CapabilityAliasTable(aliases).apply(to: device)
    }
}

/// A backend that records writes and emits nothing, so only the read-back can confirm.
actor SilentBackend: DeviceBackend {
    nonisolated let id = "homekit"
    private var devicesByID: [DeviceID: Device]
    private var readOverride: [String: JSONValue] = [:]
    var failWrites = false
    var applyWrites = true
    /// Writes snap to this step and return the snapped value, as HomeKit's adapter does with a reported step.
    var writeStep: Double?
    /// The device rounds to this step on its own: the write returns the value asked for, the read-back the rounded one.
    var deviceStep: Double?

    init(devices: [Device]) {
        devicesByID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
    }

    func configure(
        failWrites: Bool = false, applyWrites: Bool = true, writeStep: Double? = nil, deviceStep: Double? = nil
    ) {
        self.failWrites = failWrites
        self.applyWrites = applyWrites
        self.writeStep = writeStep
        self.deviceStep = deviceStep
    }

    func connect() async throws {}
    func devices() async throws -> [Device] {
        Array(devicesByID.values)
    }

    func read(_ device: DeviceID, _ cap: Capability) async throws -> JSONValue {
        devicesByID[device]?.value(of: cap) ?? .null
    }

    func write(_ device: DeviceID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue {
        if failWrites {
            throw DeviceError.unreachable(device)
        }
        let written = writeStep.map { step in value.doubleValue.map { JSONValue.number(($0 / step).rounded() * step) } }
            .flatMap(\.self) ?? value
        if applyWrites {
            let held = deviceStep
                .map { step in written.doubleValue.map { JSONValue.number(($0 / step).rounded() * step) } }
                .flatMap(\.self) ?? written
            devicesByID[device]?.state[cap.stringValue] = held
        }
        return written
    }

    nonisolated var events: AsyncStream<DeviceEvent> {
        AsyncStream { _ in }
    }
}
