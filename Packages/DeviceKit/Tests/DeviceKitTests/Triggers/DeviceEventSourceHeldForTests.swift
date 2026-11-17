// DeviceEventSourceHeldForTests — `held_for` on the Device Event trigger (ADR 0025 §3, notes 2026-11-16): a hold
// starts when the condition becomes true, is cancelled when it becomes false, is not restarted while it stays true,
// fires once when it reaches `held_for`, and re-arms only after false → true. Driven by the manual clock.

import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("DeviceEventSource held_for", .timeLimit(.minutes(1)))
struct DeviceEventSourceHeldForTests {
    typealias Fix = TriggerFixture

    static let lamp2ID = DeviceID(backend: "sim", accessory: "lamp2", service: "1")

    /// "Lamp is off for `held` seconds" on `device` (the lamp starts on).
    static func lampOff(_ held: JSONValue = 600, device: String = Fix.lampID.rawValue) -> [String: JSONValue] {
        ["device_id": .string(device), "capability": "on_off", "condition": "equals", "value": false, "held_for": held]
    }

    static func at(_ seconds: TimeInterval) -> Date {
        Fix.t0.addingTimeInterval(seconds)
    }

    static func iso(_ seconds: TimeInterval) -> JSONValue {
        .string(at(seconds).formatted(Date.ISO8601FormatStyle()))
    }

    /// Whether every sleeper on `clock` is gone within ``testWaitLimit`` (a cancelled sleeper leaves the manual
    /// clock asynchronously).
    static func sleepersGone(_ clock: ManualClock) async -> Bool {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < testWaitLimit {
            if await clock.sleeperDeadlines.isEmpty {
                return true
            }
            await Task.yield()
        }
        return false
    }

    /// Advances the clock to `seconds` after t0 and waits until the non-sentinel fires number `count`.
    private func advance(_ harness: TriggerHarness, to seconds: TimeInterval, expecting count: Int) async
        -> [DeviceTriggerFire]
    {
        let sentinel = harness.sentinelActionID
        await harness.clock.advance(to: Self.at(seconds))
        await harness.recorder.waitUntil("\(count) held fire(s)") { fires in
            fires.count { $0.actionID != sentinel } >= count
        }
        return await harness.settle()
    }

    @Test("a hold fires once at held_for, with the usual payload plus held_since and held_for_seconds")
    func firesOnce() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lampOff("10m"), slug: "light_off")
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(600))
        await harness.clock.advance(to: Self.at(599))
        #expect(await harness.settle().isEmpty)

        let fires = await advance(harness, to: 600, expecting: 1)
        #expect(fires.count == 1)
        let event = try #require(fires.first?.event)
        #expect(fires.first?.slug == "light_off")
        #expect(event["value"] == false)
        #expect(event["previous_value"] == true)
        #expect(event["changed_at"] == Self.iso(0))
        #expect(event["held_since"] == Self.iso(0))
        #expect(event["held_for_seconds"] == 600)
        #expect(event["value_text"] == "Off")

        // A repeat of the same value, and more time, fire nothing more.
        await harness.change(Fix.lampID, .onOff, false)
        await harness.clock.advance(to: Self.at(5000))
        #expect(await harness.settle().count == 1)
    }

    @Test("a change that makes the condition false cancels the hold")
    func falseCancels() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lampOff(600))
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(600))
        await harness.clock.advance(to: Self.at(300))
        await harness.change(Fix.lampID, .onOff, true)
        _ = await harness.settle()
        await harness.clock.advance(to: Self.at(700))
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(1300))

        let fires = await advance(harness, to: 1300, expecting: 1)
        #expect(fires.count == 1)
        #expect(fires.first?.event["changed_at"] == Self.iso(700))
    }

    @Test("a change that keeps the condition true does not restart the hold; value is the latest")
    func keepsTrue() async throws {
        let harness = try await TriggerHarness.make(temperature: 20)
        try await harness.register([
            "device_id": .string(Fix.sensorID.rawValue), "capability": "temperature",
            "condition": "greater_than", "value": 25, "held_for": "5m",
        ])
        await harness.change(Fix.sensorID, .temperature, 26)
        await harness.waitForWindow(closingAt: Self.at(300))
        await harness.clock.advance(to: Self.at(120))
        await harness.change(Fix.sensorID, .temperature, 27)
        _ = await harness.settle()

        let fires = await advance(harness, to: 300, expecting: 1)
        #expect(fires.count == 1)
        #expect(fires.first?.event["value"] == 27)
        #expect(fires.first?.event["previous_value"] == 20)
        #expect(fires.first?.event["held_since"] == Self.iso(0))
    }

    @Test("after a fire, false then true starts a new hold that fires again")
    func rearms() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lampOff(60))
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(60))
        #expect(await advance(harness, to: 60, expecting: 1).count == 1)

        await harness.clock.advance(to: Self.at(100))
        await harness.change(Fix.lampID, .onOff, true)
        await harness.clock.advance(to: Self.at(200))
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(260))
        let fires = await advance(harness, to: 260, expecting: 2)
        #expect(fires.count == 2)
        #expect(fires.last?.event["held_since"] == Self.iso(200))
    }

    @Test("an any trigger holds per device")
    func anyPerDevice() async throws {
        let lamp2 = makeDevice(
            id: Self.lamp2ID, name: "Lamp 2", capabilities: [.onOff], state: ["on_off": true]
        )
        let harness = try await TriggerHarness.make(extra: [lamp2])
        try await harness.register(Self.lampOff(600, device: "any"))
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(600))
        await harness.clock.advance(to: Self.at(100))
        await harness.change(Self.lamp2ID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(700))
        // The first lamp turning back on cancels only its own hold.
        await harness.clock.advance(to: Self.at(200))
        await harness.change(Fix.lampID, .onOff, true)
        _ = await harness.settle()

        let fires = await advance(harness, to: 700, expecting: 1)
        #expect(fires.count == 1)
        #expect(fires.first?.event["device"]?["id"] == .string(Self.lamp2ID.rawValue))
        #expect(fires.first?.event["held_since"] == Self.iso(100))
    }

    @Test("unregistering the trigger cancels its hold")
    func unregisterCancels() async throws {
        let harness = try await TriggerHarness.make()
        let id = try await harness.register(Self.lampOff(60))
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(60))
        await harness.source.unregister(actionID: id)
        #expect(await Self.sleepersGone(harness.clock))
        await harness.clock.advance(to: Self.at(120))
        #expect(await harness.settle().isEmpty)
    }

    @Test("stopping the source cancels pending holds; start re-arms them from when the value changed")
    func stopAndStart() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lampOff(60))
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(60))
        await harness.source.stop()
        #expect(await Self.sleepersGone(harness.clock))
        await harness.clock.advance(to: Self.at(30))
        await harness.source.start()
        await harness.waitForWindow(closingAt: Self.at(60))
        #expect(await advance(harness, to: 60, expecting: 1).count == 1)
    }

    @Test("registering while the value already matches starts the hold from when the source saw it change")
    func registerAfterSeenChange() async throws {
        let harness = try await TriggerHarness.make()
        // Another trigger on the lamp makes the source watch it, so it sees the change at t0.
        try await harness.register(["device_id": .string(Fix.lampID.rawValue), "capability": "on_off"], slug: "other")
        await harness.change(Fix.lampID, .onOff, false)
        _ = await harness.settle()
        await harness.recorder.waitUntil("the other trigger") { $0.contains { $0.slug == "other" } }
        await harness.clock.advance(to: Self.at(300))
        try await harness.register(Self.lampOff(600), slug: "held")
        await harness.waitForWindow(closingAt: Self.at(600))

        let fires = await advance(harness, to: 600, expecting: 2).filter { $0.slug == "held" }
        #expect(fires.count == 1)
        #expect(fires.first?.event["held_since"] == Self.iso(0))
        #expect(fires.first?.event["previous_value"] == true)
    }

    @Test("registering while the value already matches, with no change seen, holds from registration time")
    func registerWithoutSeenChange() async throws {
        let harness = try await TriggerHarness.make(temperature: 20)
        await harness.clock.advance(to: Self.at(50))
        try await harness.register([
            "device_id": .string(Fix.sensorID.rawValue), "capability": "temperature",
            "condition": "less_than", "value": 25, "held_for": 60,
        ])
        await harness.waitForWindow(closingAt: Self.at(110))
        let fires = await advance(harness, to: 110, expecting: 1)
        #expect(fires.count == 1)
        #expect(fires.first?.event["held_since"] == Self.iso(50))
        #expect(fires.first?.event["previous_value"] == .null)
        #expect(fires.first?.event["held_for_seconds"] == 60)
    }

    @Test("re-registering after a fire does not fire the same stretch again")
    func reregisterSameStretch() async throws {
        let harness = try await TriggerHarness.make()
        let id = ActionID()
        try await harness.register(Self.lampOff(60), id: id)
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(60))
        #expect(await advance(harness, to: 60, expecting: 1).count == 1)

        await harness.source.unregister(actionID: id)
        try await harness.register(Self.lampOff(60), id: id)
        #expect(await harness.clock.sleeperDeadlines.isEmpty)
        await harness.clock.advance(to: Self.at(500))
        #expect(await harness.settle().count == 1)

        // A new stretch still fires.
        await harness.change(Fix.lampID, .onOff, true)
        await harness.change(Fix.lampID, .onOff, false)
        await harness.waitForWindow(closingAt: Self.at(560))
        #expect(await advance(harness, to: 560, expecting: 2).count == 2)
    }

    @Test("held_for on a button is refused at registration; held_for with a crossing is refused by the config")
    func refusals() async throws {
        let buttonID = DeviceID(backend: "sim", accessory: "button", service: "1")
        let button = makeDevice(id: buttonID, name: "Button", type: .button, capabilities: [.button])
        let harness = try await TriggerHarness.make(extra: [button])
        let error = await #expect(throws: DeviceTriggerError.self) {
            try await harness.register([
                "device_id": .string(buttonID.rawValue), "capability": "button", "condition": "equals",
                "value": "single", "held_for": 5,
            ])
        }
        #expect(error?.issues.map(\.field) == ["held_for"])
        await #expect(throws: DeviceTriggerError.self) {
            try await harness.register([
                "device_id": .string(Fix.sensorID.rawValue), "capability": "temperature",
                "condition": "crosses_above", "value": 25, "held_for": 5,
            ])
        }
    }
}
