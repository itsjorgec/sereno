import DeviceKit
import FlowEngine
import FlowServices
import Foundation
import Testing

/// D-45: testing a trigger (or its successor) with no recorded run uses a live sample, not the declared shape.
@Suite("AppRuntime trigger live samples", .timeLimit(.minutes(1)))
struct AppRuntimeTriggerSampleTests {
    typealias Harness = RuntimeHarness

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        return harness
    }

    private func test(_ harness: Harness, _ flow: Flow, _ slug: Slug) async throws -> ActionTestResult {
        let saved = try await harness.save(flow)
        return try await harness.runtime.testAction(flowID: saved.id, actionID: #require(saved.action(slug)).id)
    }

    private func deviceFlow(_ config: [String: JSONValue] = Harness.deviceTrigger()) -> Flow {
        Harness.flow("sample", trigger: .deviceEvent, config)
    }

    @Test("Device Event trigger: the seeded value, null previous, the real payload keys")
    func deviceEventSample() async throws {
        let harness = try await started()
        await harness.setTemperature(21.5, from: 20)
        try await harness.waitUntil("hub caches the value") {
            await harness.runtime.deviceHub?.device(Harness.climateID)?.value(of: .temperature) == .number(21.5)
        }
        let result = try await test(harness, deviceFlow(), "start")
        #expect(result.inputSource == .liveSample)
        let sample = result.inputUsed
        #expect(sample["value"] == .number(21.5))
        #expect(sample["previous_value"] == .null)
        #expect(sample["live_sample"] == true)
        #expect(sample["capability"] == "temperature")
        #expect(sample["device"]?["id"]?.stringValue == Harness.climateID.rawValue)
        #expect(sample["device"]?["name"]?.stringValue != nil)
        #expect(sample["device"]?["type"]?.stringValue != nil)
        #expect(sample["changed_at"]?.stringValue?.hasPrefix("2026-") == true)
        #expect(sample["declared_shape"] == nil)
        await harness.runtime.stop()
    }

    @Test("a held trigger's sample carries held_since (as changed_at) and held_for_seconds; without it, neither")
    func heldForSample() async throws {
        let harness = try await started()
        await harness.setTemperature(21.5, from: 20)
        try await harness.waitUntil("hub caches the value") {
            await harness.runtime.deviceHub?.device(Harness.climateID)?.value(of: .temperature) == .number(21.5)
        }
        let held = deviceFlow([
            "device_id": .string(Harness.climateID.rawValue), "capability": "temperature",
            "condition": "greater_than", "value": 20, "held_for": "10m",
        ])
        let sample = try await test(harness, held, "start").inputUsed
        #expect(sample["held_for_seconds"] == 600)
        #expect(sample["held_since"] != nil)
        #expect(sample["held_since"] == sample["changed_at"])

        let plain = try await test(
            harness, Harness.flow("plain", trigger: .deviceEvent, Harness.deviceTrigger()), "start"
        ).inputUsed
        #expect(plain["held_since"] == nil)
        #expect(plain["held_for_seconds"] == nil)
        await harness.runtime.stop()
    }

    @Test("a downstream action gets the same live sample as its trigger input")
    func downstreamGetsSample() async throws {
        let harness = try await started()
        await harness.setTemperature(18, from: 17)
        try await harness.waitUntil("hub caches the value") {
            await harness.runtime.deviceHub?.device(Harness.climateID)?.value(of: .temperature) == .number(18)
        }
        let flow = try await harness.save(deviceFlow())
        let transform = try #require(flow.actions.first { !$0.isTrigger })
        let result = try await harness.runtime.testAction(flowID: flow.id, actionID: transform.id)
        #expect(result.inputSource == .liveSample)
        #expect(result.inputUsed["value"] == .number(18))
        #expect(result.inputUsed["live_sample"] == true)
        await harness.runtime.stop()
    }

    @Test("an unknown device falls back to the declared shape")
    func unknownDeviceFallsBack() async throws {
        let harness = try await started()
        let config: [String: JSONValue] = ["device_id": "homekit:nope:nope", "capability": "temperature"]
        let result = try await test(harness, deviceFlow(config), "start")
        #expect(result.inputSource == .declaredShape)
        #expect(result.inputUsed["declared_shape"] == true)
        #expect(result.inputUsed["live_sample"] == nil)
        await harness.runtime.stop()
    }

    @Test("the first of device_ids is used when several are configured")
    func deviceIDsFirst() async throws {
        let harness = try await started()
        await harness.setTemperature(19, from: 18)
        try await harness.waitUntil("hub caches the value") {
            await harness.runtime.deviceHub?.device(Harness.climateID)?.value(of: .temperature) == .number(19)
        }
        let config: [String: JSONValue] = [
            "device_ids": [.string(Harness.climateID.rawValue), "homekit:other:other"], "capability": "temperature",
        ]
        let result = try await test(harness, deviceFlow(config), "start")
        #expect(result.inputSource == .liveSample)
        #expect(result.inputUsed["value"] == .number(19))
        await harness.runtime.stop()
    }

    @Test("device_id \"any\": the sample comes from the first device by name that reports the capability")
    func anyDeviceSample() async throws {
        let harness = try await started()
        try await harness.waitUntil("hub has devices") {
            await harness.runtime.deviceHub?.device(Harness.climateID) != nil
        }
        let devices = await harness.runtime.deviceHub?.devices() ?? []
        let expected = try #require(devices.filter { $0.capabilities.contains(.temperature) }
            .min { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) })
        let result = try await test(harness, deviceFlow(["device_id": "any", "capability": "temperature"]), "start")
        #expect(result.inputSource == .liveSample)
        #expect(result.inputUsed["device"]?["id"]?.stringValue == expected.id.rawValue)
        #expect(result.inputUsed["device"]?["name"]?.stringValue == expected.name)
        #expect(result.inputUsed["capability"] == "temperature")
        #expect(result.inputUsed["live_sample"] == true)

        let nobody = Harness.flow("nobody", trigger: .deviceEvent, ["device_id": "any", "capability": "custom(nobody)"])
        let none = try await test(harness, nobody, "start")
        #expect(none.inputSource == .declaredShape, "no device reports it yet")
        await harness.runtime.stop()
    }

    @Test("Schedule cron trigger: fired_at is in the future, with the real keys")
    func scheduleCronSample() async throws {
        let harness = try await started()
        let config: [String: JSONValue] = ["mode": "cron", "expression": "*/5 * * * *", "timezone": "UTC"]
        let flow = Harness.flow("sched", trigger: .schedule, config)
        let result = try await test(harness, flow, "start")
        #expect(result.inputSource == .liveSample)
        let text = try #require(result.inputUsed["fired_at"]?.stringValue)
        let fired = try Date(text, strategy: Date.ISO8601FormatStyle(timeZoneSeparator: .colon))
        #expect(fired > Harness.t0)
        #expect(result.inputUsed["scheduled_for"]?.stringValue == text)
        #expect(result.inputUsed["mode"] == "cron")
        #expect(result.inputUsed["live_sample"] == true)
        await harness.runtime.stop()
    }

    @Test("Schedule with an invalid config falls back to the declared shape")
    func scheduleInvalidFallsBack() async throws {
        let harness = try await started()
        let flow = Harness.flow("sched", trigger: .schedule, ["mode": "cron", "expression": "nonsense"])
        let result = try await test(harness, flow, "start")
        #expect(result.inputSource == .declaredShape)
        await harness.runtime.stop()
    }

    @Test("a solar Schedule needs the stored location, then yields a future sunrise")
    func solarSample() async throws {
        let harness = try await started()
        let flow = Harness.flow("solar", trigger: .schedule, ["mode": "sunrise", "offset_minutes": -10])
        let saved = try await harness.save(flow)
        let trigger = try #require(saved.action("start")).id
        let without = try await harness.runtime.testAction(flowID: saved.id, actionID: trigger)
        #expect(without.inputSource == .declaredShape)
        try await harness.runtime.setLocation(latitude: 41.9, longitude: -87.6)
        let with = try await harness.runtime.testAction(flowID: saved.id, actionID: trigger)
        #expect(with.inputSource == .liveSample)
        #expect(with.inputUsed["fired_at"]?.stringValue != nil)
        await harness.runtime.stop()
    }

    @Test("Webhook trigger: an example request on the configured path")
    func webhookSample() async throws {
        let harness = try await started()
        let flow = Harness.flow("hook", trigger: .webhook, ["path": "deploy"])
        let result = try await test(harness, flow, "start")
        #expect(result.inputSource == .liveSample)
        let sample = result.inputUsed
        #expect(sample["method"] == "POST")
        #expect(sample["path"] == "/hooks/deploy")
        #expect(sample["headers"]?["content-type"] == "application/json")
        #expect(sample["query"] == [:])
        #expect(sample["body"]?["example"] == true)
        #expect(sample["live_sample"] == true)
        await harness.runtime.stop()
    }

    @Test("a provided input still wins over the live sample")
    func providedWins() async throws {
        let harness = try await started()
        let saved = try await harness.save(deviceFlow())
        let id = try #require(saved.action("start")).id
        let result = try await harness.runtime.testAction(flowID: saved.id, actionID: id, input: ["x": 1])
        #expect(result.inputSource == .provided)
        await harness.runtime.stop()
    }
}
