// DeviceEventSourceAnyTests — a Device Event trigger with `device_id: "any"` (ADR 0032 §2): one registration,
// matched by capability, fires for every device that reports it with that device's own payload.

import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("DeviceEventSource — device_id \"any\"", .timeLimit(.minutes(1)))
struct DeviceEventSourceAnyTests {
    typealias Fix = TriggerFixture

    static func anyTemperature(_ extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        ["device_id": "any", "capability": "temperature"].merging(extra) { $1 }
    }

    static func bath(temperature: JSONValue = 50) -> Device {
        makeDevice(
            id: Fix.bathID, name: "Bath sensor", room: "Bathroom", type: .sensor,
            capabilities: [.temperature], state: ["temperature": temperature]
        )
    }

    @Test("one registration fires for two devices, each with its own device, value and previous value")
    func firesForEveryDevice() async throws {
        let harness = try await TriggerHarness.make(extra: [Self.bath()])
        try await harness.register(Self.anyTemperature())
        #expect(await harness.source.registeredActionIDs.count == 2, "the trigger plus the sentinel")
        await harness.change(Fix.sensorID, .temperature, 21)
        await harness.change(Fix.bathID, .temperature, 55)
        let fires = await harness.settle()
        #expect(fires.count == 2)
        let sensor = try #require(fires.first { $0.event["device"]?["id"]?.stringValue == Fix.sensorID.rawValue })
        let bath = try #require(fires.first { $0.event["device"]?["id"]?.stringValue == Fix.bathID.rawValue })
        #expect(sensor.event["value"] == 21)
        #expect(sensor.event["previous_value"] == 20)
        #expect(sensor.event["device"]?["name"] == "Sensor")
        #expect(bath.event["value"] == 55)
        #expect(bath.event["previous_value"] == 50)
        #expect(bath.event["device"]?["name"] == "Bath sensor")
        #expect(bath.event["device"]?["room"] == "Bathroom")
        #expect(bath.event["device"]?["type"] == "sensor")
        #expect(Set(fires.map(\.actionID)).count == 1)
    }

    @Test("a device that lacks the capability never fires it")
    func otherCapabilitiesDoNotFire() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.anyTemperature())
        await harness.change(Fix.lampID, .brightness, 80)
        await harness.change(Fix.lampID, .onOff, false)
        await harness.change(Fix.sensorID, .motion, true)
        #expect(await harness.settle().isEmpty)
    }

    @Test("conditions and only_if_changed apply per device")
    func conditionPerDevice() async throws {
        let harness = try await TriggerHarness.make(extra: [Self.bath(temperature: 30)])
        try await harness.register(Self.anyTemperature(["condition": "crosses_above", "value": 25]))
        await harness.change(Fix.sensorID, .temperature, 26) // 20 → 26 crosses
        await harness.change(Fix.bathID, .temperature, 31) // 30 → 31 was already above
        await harness.change(Fix.bathID, .temperature, 31) // repeat, dropped
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["device"]?["id"]?.stringValue == Fix.sensorID.rawValue)
    }

    @Test("a device paired after registration is watched too")
    func laterDevice() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.anyTemperature())
        await harness.backend.simulate(.deviceAdded(Self.bath(temperature: 40)))
        _ = await harness.settle() // the source consumes in order: the hub has the device now
        await harness.change(Fix.bathID, .temperature, 41)
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["previous_value"] == 40)
        #expect(fires.first?.event["device"]?["name"] == "Bath sensor")
    }

    @Test("debounce keeps one window per device")
    func debouncePerDevice() async throws {
        let harness = try await TriggerHarness.make(extra: [Self.bath()])
        try await harness.register(Self.anyTemperature(["debounce_ms": 500]))
        await harness.change(Fix.sensorID, .temperature, 21)
        await harness.change(Fix.bathID, .temperature, 51)
        await harness.change(Fix.bathID, .temperature, 52)
        #expect(await harness.settle().isEmpty)
        await harness.clock.advance(to: Fix.t0.addingTimeInterval(0.5))
        await harness.recorder
            .waitUntil("two fires of the watch trigger") { fires in fires.count { $0.slug == "watch" } == 2 }
        let fires = await harness.settle()
        let byDevice = Dictionary(fires.map { ($0.event["device"]?["id"]?.stringValue ?? "", $0.event) }) { $1 }
        #expect(byDevice[Fix.sensorID.rawValue]?["value"] == 21)
        #expect(byDevice[Fix.sensorID.rawValue]?["previous_value"] == 20)
        #expect(byDevice[Fix.bathID.rawValue]?["value"] == 52)
        #expect(byDevice[Fix.bathID.rawValue]?["previous_value"] == 50)
    }

    @Test("unregistering stops it and drops every open window; re-registering resumes")
    func unregisterAndReregister() async throws {
        let harness = try await TriggerHarness.make(extra: [Self.bath()])
        let id = try await harness.register(Self.anyTemperature(["debounce_ms": 100]))
        await harness.change(Fix.sensorID, .temperature, 21)
        await harness.change(Fix.bathID, .temperature, 51)
        _ = await harness.settle()
        await harness.source.unregister(actionID: id)
        await harness.clock.advance(by: 1)
        await harness.change(Fix.bathID, .temperature, 52)
        #expect(await harness.settle().isEmpty)

        try await harness.register(Self.anyTemperature(), id: id)
        await harness.change(Fix.bathID, .temperature, 53)
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["previous_value"] == 52)
    }

    @Test("reconcile diffs every device reporting the capability")
    func reconcileEveryDevice() async throws {
        let harness = try await TriggerHarness.make(extra: [Self.bath()])
        try await harness.register(Self.anyTemperature())
        await harness.source.stop()
        let stream = await harness.hub.events()
        await harness.change(Fix.bathID, .temperature, 60)
        let seen = await firstEvent(in: stream) { event in
            if case let .stateChanged(device, _, _, _, _) = event {
                device == Fix.bathID
            } else {
                false
            }
        }
        #expect(seen != nil, "the hub cached the new value")
        await harness.source.reconcile()
        await harness.source.start()
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["device"]?["id"]?.stringValue == Fix.bathID.rawValue)
        #expect(fires.first?.event["value"] == 60)
    }

    @Test("\"any\" still validates the capability and the value, and needs no device in the Home")
    func registrationChecks() async throws {
        let harness = try await TriggerHarness.make()
        func issues(_ config: [String: JSONValue]) async -> [String] {
            do throws(DeviceTriggerError) {
                try await harness.source.register(
                    flowID: harness.flowID, actionID: ActionID(), slug: "probe", config: config
                )
                return []
            } catch {
                return error.issues.map(\.field)
            }
        }
        #expect(await issues(["device_id": "any", "capability": "warp"]) == ["capability"])
        #expect(await issues(["device_id": "any"]) == ["capability"])
        #expect(await issues(["device_id": "", "capability": "humidity"]) == ["device_id"])
        #expect(await issues(Self.anyTemperature(["condition": "between", "value": [30, 10]])) == ["value"])
        #expect(await issues(["device_id": "any", "capability": "humidity"]).isEmpty, "no humidity sensor yet")
    }
}
