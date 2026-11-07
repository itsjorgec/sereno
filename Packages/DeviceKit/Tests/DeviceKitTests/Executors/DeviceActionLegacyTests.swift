import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// Device Action on capability set v2 (ADR 0034 §5, §7; D-113), on `SimulatedBackend`: a legacy `custom(<UUID>)`
/// resolves on the device, a read-only implementation fails before writing, and a word the device type cannot take
/// fails with a message naming the capability to use.
@Suite("DeviceActionExecutor capability set v2", .timeLimit(.minutes(1)))
struct DeviceActionLegacyTests {
    typealias Fix = ExecutorFixture
    typealias Char = HAPCharacteristic

    static let fanID = DeviceID(backend: "simulated", accessory: "FAN", service: "SVC")
    static let heaterID = DeviceID(backend: "simulated", accessory: "HC", service: "SVC")
    static let speed = "custom(\(Char.rotationSpeed))"

    /// A fan whose direction HomeKit marks read-only, and a heater-cooler.
    static func hub() async throws -> (DeviceHub, SimulatedBackend) {
        let fixture = Data("""
        {"devices": [
          {"id": "\(fanID.rawValue)", "backend": "simulated", "name": "Fan", "type": "fan",
           "capabilities": ["on_off", "fan_speed", "fan_direction"], "reachable": true,
           "state": {"on_off": true, "fan_speed": 50, "fan_direction": "clockwise"},
           "read_only_capabilities": ["fan_direction"]},
          {"id": "\(heaterID.rawValue)", "backend": "simulated", "name": "Heat Pump", "type": "heater_cooler",
           "capabilities": ["on_off", "thermostat_mode"], "reachable": true,
           "state": {"on_off": true, "thermostat_mode": "heat"}}
        ]}
        """.utf8)
        let backend = try SimulatedBackend(snapshotData: fixture)
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        return (hub, backend)
    }

    static func executor(_ hub: DeviceHub) -> DeviceActionExecutor {
        DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
    }

    static func error(_ executor: DeviceActionExecutor, _ config: [String: JSONValue]) async -> ActionError? {
        do {
            _ = try await executor.execute(Fix.input(config))
            return nil
        } catch {
            return error as? ActionError
        }
    }

    @Test("set with a legacy custom(Rotation Speed) writes fan_speed")
    func setLegacy() async throws {
        let (hub, backend) = try await Self.hub()
        let result = try await Self.executor(hub).execute(Fix.input(Fix.config(Self.fanID, Self.speed, 75)))
        #expect(result.output["capability"] == "fan_speed")
        #expect(result.output["verified"] == true)
        #expect(try await backend.read(Self.fanID, .fanSpeed) == 75)
    }

    @Test("a capability the device marks read-only fails capability_not_writable before writing (D-113)")
    func readOnly() async throws {
        let (hub, backend) = try await Self.hub()
        let error = await Self.error(Self.executor(hub), Fix.config(Self.fanID, "fan_direction", "counter_clockwise"))
        #expect(error?.code == DeviceActionExecutor.Code.capabilityNotWritable)
        #expect(error?.message.contains("read only") == true)
        #expect(try await backend.read(Self.fanID, .fanDirection) == "clockwise", "nothing was written")
    }

    @Test("a Heater-Cooler's thermostat_mode off fails invalid_value naming on_off (ADR 0034 §5)")
    func heaterCoolerOff() async throws {
        let (hub, backend) = try await Self.hub()
        let executor = Self.executor(hub)
        let error = await Self.error(executor, Fix.config(Self.heaterID, "thermostat_mode", "off"))
        #expect(error?.code == DeviceActionExecutor.Code.invalidValue)
        #expect(error?.message.contains("on_off") == true)
        #expect(try await backend.read(Self.heaterID, .thermostatMode) == "heat")
        let cool = try await executor.execute(Fix.input(Fix.config(Self.heaterID, "thermostat_mode", "cool")))
        #expect(cool.output["verified"] == true)
    }

    @Test("get with a legacy custom reads what it became, in the single and the list form")
    func getLegacy() async throws {
        let (hub, _) = try await Self.hub()
        let executor = Self.executor(hub)
        let single = try await executor.execute(Fix.input([
            "mode": "get", "device_id": .string(Self.fanID.rawValue), "capability": .string(Self.speed),
        ]))
        #expect(single.output["capability"] == "fan_speed")
        #expect(single.output["value"] == 50)
        let any = try await executor.execute(Fix.input([
            "mode": "get", "device_id": "any", "capability": .string(Self.speed),
        ]))
        #expect(any.output["capability"] == "fan_speed")
        #expect(any.output["count"] == 1)
        #expect(any.output["readings"]?.arrayValue?.first?["value"] == 50)
    }

    @Test("a legacy custom the device does not have is still unsupported_capability")
    func getAbsent() async throws {
        let (hub, _) = try await Self.hub()
        let error = await Self.error(Self.executor(hub), [
            "mode": "get", "device_id": .string(Self.heaterID.rawValue), "capability": .string(Self.speed),
        ])
        #expect(error?.code == DeviceError.unsupportedCapability(Self.heaterID, .custom(Char.rotationSpeed)).code)
    }
}
