import DeviceKit
import FlowEngine
import Foundation
import Testing

/// ADR 0034 §7 run-time fallback: a Device Event trigger whose config names a legacy `custom(<UUID>)` (an import
/// the migration never saw) watches the standard capability that characteristic became.
@Suite("DeviceEventSource legacy capabilities (ADR 0034 §7)", .timeLimit(.minutes(1)))
struct DeviceEventSourceLegacyTests {
    typealias Fix = TriggerFixture
    typealias Char = HAPCharacteristic

    static let fanID = DeviceID(backend: "sim", accessory: "fan", service: "1")
    static let heaterID = DeviceID(backend: "sim", accessory: "heater", service: "1")
    static let fan = makeDevice(
        id: fanID, name: "Fan", type: .fan, capabilities: [.onOff, .fanSpeed], state: ["on_off": true, "fan_speed": 30]
    )

    static func config(_ device: String, _ characteristic: String) -> [String: JSONValue] {
        ["device_id": .string(device), "capability": .string("custom(\(characteristic))"), "condition": "changed"]
    }

    @Test("a known fan's custom(Rotation Speed) trigger fires on fan_speed and reports fan_speed")
    func knownDevice() async throws {
        let harness = try await TriggerHarness.make(extra: [Self.fan])
        try await harness.register(Self.config(Self.fanID.rawValue, Char.rotationSpeed))
        await harness.change(Self.fanID, .fanSpeed, 60)
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["capability"] == "fan_speed")
        #expect(fires.first?.event["previous_value"] == 30, "seeded from the device's fan_speed")
    }

    @Test("a device not known yet: a type-restricted characteristic (Active) is watched as its new capability too")
    func unknownDeviceRestrictedAlias() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.config(Self.heaterID.rawValue, Char.active))
        await harness.backend.simulate(.deviceAdded(makeDevice(
            id: Self.heaterID, name: "Heat Pump", type: .heaterCooler, capabilities: [.onOff, .thermostatMode],
            state: ["on_off": false, "thermostat_mode": "heat"]
        )))
        await harness.change(Self.heaterID, .onOff, true)
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["capability"] == "on_off")
    }

    @Test("that alias is seeded when the device arrives and reconciled after a stop")
    func unknownDeviceAliasReconciles() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.config(Self.heaterID.rawValue, Char.active))
        await harness.backend.simulate(.deviceAdded(makeDevice(
            id: Self.heaterID, name: "Heat Pump", type: .heaterCooler, capabilities: [.onOff, .thermostatMode],
            state: ["on_off": false, "thermostat_mode": "heat"]
        )))
        #expect(await harness.settle().isEmpty)
        await harness.source.stop()
        let observer = await harness.hub.events()
        await harness.change(Self.heaterID, .onOff, true)
        _ = await firstEvent(in: observer, timeout: .seconds(1)) { event in
            if case .stateChanged(Self.heaterID, .onOff, true, _, _) = event {
                return true
            }
            return false
        }
        await harness.source.start()
        await harness.source.reconcile()
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["capability"] == "on_off")
        #expect(fires.first?.event["previous_value"] == false, "seeded from the device when it arrived")
    }

    @Test("\"any\" resolves a characteristic that moved on every type, never a type-restricted one")
    func anyDevice() async throws {
        let harness = try await TriggerHarness.make(extra: [Self.fan])
        let speed = try await harness.register(Self.config("any", Char.rotationSpeed), slug: "speed")
        try await harness.register(Self.config("any", Char.active), slug: "active")
        await harness.change(Self.fanID, .fanSpeed, 70)
        await harness.change(Fix.lampID, .onOff, false)
        let fires = await harness.settle()
        #expect(fires.map(\.actionID) == [speed], "the lamp's on_off is not a heater-cooler's Active")
    }

    @Test("a known device that has neither the custom nor what it became is refused as before")
    func refusedWhenAbsent() async throws {
        let harness = try await TriggerHarness.make(extra: [Self.fan])
        await #expect(throws: DeviceTriggerError.self) {
            try await harness.register(Self.config(Self.fanID.rawValue, Char.rotationDirection))
        }
        await #expect(throws: DeviceTriggerError.self) {
            try await harness.register(Self.config(Fix.lampID.rawValue, Char.rotationSpeed))
        }
    }
}
