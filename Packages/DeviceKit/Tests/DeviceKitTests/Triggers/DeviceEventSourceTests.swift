import DeviceKit
import FlowEngine
import Foundation
import Testing

/// DeviceEventSource on SimulatedBackend + DeviceHub + ManualClock (PRD §7.1 T1, ADR 0025 §2–§3).
@Suite("DeviceEventSource", .timeLimit(.minutes(1)))
struct DeviceEventSourceTests {
    typealias Fix = TriggerFixture

    static func temperature(_ condition: String, _ value: JSONValue? = nil, _ extra: [String: JSONValue] = [:])
        -> [String: JSONValue]
    {
        var config: [String: JSONValue] = [
            "device_id": .string(Fix.sensorID.rawValue), "capability": "temperature", "condition": .string(condition),
        ]
        config["value"] = value
        return config.merging(extra) { $1 }
    }

    // MARK: - Conditions

    struct ConditionCase: Sendable, CustomTestStringConvertible {
        let condition: String
        let target: JSONValue?
        let previous: JSONValue?
        let value: JSONValue
        let fires: Bool
        var extra: [String: JSONValue] = [:]

        var testDescription: String {
            "\(condition) \(target.map { "\($0)" } ?? "-"): \(previous.map { "\($0)" } ?? "unknown") → \(value)"
                + (fires ? " fires" : " does not fire")
        }
    }

    static let conditionCases: [ConditionCase] = [
        ConditionCase(condition: "changed", target: nil, previous: 20, value: 21, fires: true),
        ConditionCase(
            condition: "changed",
            target: nil,
            previous: 20,
            value: 20,
            fires: false,
            extra: ["only_if_changed": false]
        ),
        ConditionCase(condition: "changed", target: nil, previous: nil, value: 20, fires: true),
        ConditionCase(condition: "equals", target: 25, previous: 20, value: 25, fires: true),
        ConditionCase(condition: "equals", target: 25, previous: 20, value: 24, fires: false),
        ConditionCase(condition: "equals", target: 25, previous: 20, value: "25", fires: true),
        ConditionCase(condition: "greater_than", target: 22, previous: 20, value: 23, fires: true),
        ConditionCase(condition: "greater_than", target: 22, previous: 20, value: 22, fires: false),
        ConditionCase(condition: "greater_than", target: 22, previous: 20, value: "23.5", fires: true),
        ConditionCase(condition: "greater_than", target: 22, previous: 20, value: "hot", fires: false),
        ConditionCase(condition: "less_than", target: 18, previous: 20, value: 17, fires: true),
        ConditionCase(condition: "less_than", target: 18, previous: 20, value: 18, fires: false),
        ConditionCase(condition: "between", target: [18, 22], previous: 20, value: 18, fires: true),
        ConditionCase(condition: "between", target: [18, 22], previous: 20, value: 22, fires: true),
        ConditionCase(condition: "between", target: [18, 22], previous: 20, value: "21", fires: true),
        ConditionCase(condition: "between", target: [18, 22], previous: 20, value: 22.5, fires: false),
        ConditionCase(condition: "between", target: [18, 22], previous: 20, value: 17.9, fires: false),
        ConditionCase(condition: "crosses_above", target: 22, previous: 20, value: 23, fires: true),
        ConditionCase(condition: "crosses_above", target: 22, previous: 22, value: 23, fires: true),
        ConditionCase(condition: "crosses_above", target: 22, previous: 23, value: 24, fires: false),
        ConditionCase(condition: "crosses_above", target: 22, previous: 20, value: 22, fires: false),
        ConditionCase(condition: "crosses_above", target: 22, previous: nil, value: 23, fires: false),
        ConditionCase(condition: "crosses_below", target: 18, previous: 20, value: 17, fires: true),
        ConditionCase(condition: "crosses_below", target: 18, previous: "19", value: "17", fires: true),
        ConditionCase(condition: "crosses_below", target: 18, previous: 17, value: 16, fires: false),
        ConditionCase(condition: "crosses_below", target: 18, previous: nil, value: 17, fires: false),
    ]

    @Test("condition", arguments: conditionCases)
    func condition(_ item: ConditionCase) async throws {
        let harness = try await TriggerHarness.make(temperature: item.previous)
        try await harness.register(Self.temperature(item.condition, item.target, item.extra))
        await harness.change(Fix.sensorID, .temperature, item.value)
        let fires = await harness.settle()
        #expect(fires.count == (item.fires ? 1 : 0))
    }

    // MARK: - only_if_changed

    @Test("only_if_changed (default true) drops a value equal to the previous one")
    func onlyIfChangedOn() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.temperature("equals", 20))
        await harness.change(Fix.sensorID, .temperature, 20)
        await harness.change(Fix.sensorID, .temperature, "20")
        #expect(await harness.settle().isEmpty)
    }

    @Test("only_if_changed false fires on a repeated value")
    func onlyIfChangedOff() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.temperature("equals", 20, ["only_if_changed": false]))
        await harness.change(Fix.sensorID, .temperature, 20)
        await harness.change(Fix.sensorID, .temperature, 20)
        #expect(await harness.settle().count == 2)
    }

    // MARK: - Debounce

    @Test("debounce coalesces three changes within 200 ms into one fire with the last value")
    func debounceCoalesces() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.temperature("changed", nil, ["debounce_ms": 500]))
        await harness.change(Fix.sensorID, .temperature, 21)
        await harness.waitForWindow(closingAt: Fix.t0.addingTimeInterval(0.5))
        await harness.clock.advance(by: 0.1)
        await harness.change(Fix.sensorID, .temperature, 22)
        await harness.clock.advance(by: 0.1)
        await harness.change(Fix.sensorID, .temperature, 23)
        #expect(await harness.settle().isEmpty)

        await harness.clock.advance(to: Fix.t0.addingTimeInterval(0.5))
        await harness.recorder.waitUntil("two fires (sentinel and watch)") { $0.count == 2 }
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["value"] == 23)
        #expect(fires.first?.event["previous_value"] == 20)
        #expect(fires.first?.event["changed_at"] == "2026-09-30T12:00:00Z")
    }

    @Test("a debounce window that ends where it started does not fire")
    func debounceNetZero() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.temperature("changed", nil, ["debounce_ms": 250]))
        await harness.change(Fix.sensorID, .temperature, 25)
        await harness.waitForWindow(closingAt: Fix.t0.addingTimeInterval(0.25))
        await harness.change(Fix.sensorID, .temperature, 20)
        _ = await harness.settle()
        await harness.clock.advance(by: 0.25)
        // A second window proves the first one closed without firing.
        await harness.change(Fix.sensorID, .temperature, 26)
        await harness.waitForWindow(closingAt: Fix.t0.addingTimeInterval(0.5))
        await harness.clock.advance(by: 0.25)
        await harness.recorder
            .waitUntil("a fire of the watch trigger") { fires in fires.contains { $0.slug == "watch" } }
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["value"] == 26)
    }

    @Test("unregistering drops an open debounce window")
    func unregisterDropsWindow() async throws {
        let harness = try await TriggerHarness.make()
        let id = try await harness.register(Self.temperature("changed", nil, ["debounce_ms": 100]))
        await harness.change(Fix.sensorID, .temperature, 21)
        await harness.waitForWindow(closingAt: Fix.t0.addingTimeInterval(0.1))
        await harness.source.unregister(actionID: id)
        await harness.clock.advance(by: 1)
        #expect(await harness.settle().isEmpty)
    }

    // MARK: - Registration

    @Test("registration rejects a malformed device id, an unknown or absent capability, and missing keys")
    func registrationErrors() async throws {
        let harness = try await TriggerHarness.make()
        func issues(_ config: [String: JSONValue]) async -> [String] {
            do throws(DeviceTriggerError) {
                try await harness.source.register(
                    flowID: harness.flowID, actionID: ActionID(), slug: "bad", config: config
                )
                return []
            } catch {
                return error.issues.map(\.field)
            }
        }
        #expect(await issues(["device_id": "not-a-device", "capability": "temperature"]) == ["device_id"])
        #expect(await issues(["device_id": .string(Fix.sensorID.rawValue), "capability": "warp"]) == ["capability"])
        #expect(await issues(["device_id": .string(Fix.sensorID.rawValue), "capability": "brightness"])
            == ["capability"])
        let missing = await issues([:])
        #expect(missing.contains("device_id"))
        #expect(missing.contains("capability"))
        #expect(await issues(Self.temperature("between", [30, 10])) == ["value"])
        #expect(await issues(Self.temperature("equals", "{{ missing(")) == ["value"])
        #expect(await harness.source.registeredActionIDs == [harness.sentinelActionID])
    }

    @Test("a device the hub does not know yet is accepted")
    func unknownDeviceAccepted() async throws {
        let harness = try await TriggerHarness.make()
        let later = DeviceID(backend: "sim", accessory: "later", service: "1")
        let id = try await harness.register(["device_id": .string(later.rawValue), "capability": "motion"])
        #expect(await harness.source.registeredActionIDs.contains(id))
    }

    @Test("unregister stops fires")
    func unregisterStopsFires() async throws {
        let harness = try await TriggerHarness.make()
        let id = try await harness.register(Self.temperature("changed"))
        await harness.change(Fix.sensorID, .temperature, 21)
        #expect(await harness.settle().count == 1)
        await harness.source.unregister(actionID: id)
        await harness.change(Fix.sensorID, .temperature, 22)
        #expect(await harness.settle().count == 1)
    }

    // MARK: - Emitted event

    @Test("the fire carries the flow, action, slug and the PRD §7.1 T1 event")
    func eventShape() async throws {
        let harness = try await TriggerHarness.make()
        let id = try await harness.register(
            ["device_id": .string(Fix.lampID.rawValue), "capability": "brightness"], slug: "lamp_changed"
        )
        // The previous value comes from the source's last-seen map (40), not the event's own `previous`.
        await harness.change(Fix.lampID, .brightness, 55, previous: 999)
        let fire = try #require(await harness.settle().first)
        #expect(fire.flowID == harness.flowID)
        #expect(fire.actionID == id)
        #expect(fire.slug == "lamp_changed")
        #expect(fire.event == [
            "device": [
                "id": .string(Fix.lampID.rawValue), "name": "Lamp", "home": .null, "room": "Living Room",
                "type": "light",
            ],
            "capability": "brightness",
            "capability_name": "Brightness",
            "value": 55,
            "value_text": "55%",
            "previous_value": 40,
            "previous_value_text": "40%",
            "changed_at": "2026-09-30T12:00:00Z",
        ])
    }

    @Test("previous_value falls back to the event's previous, then null")
    func previousFallback() async throws {
        let harness = try await TriggerHarness.make(temperature: nil)
        try await harness.register(Self.temperature("changed"))
        await harness.change(Fix.sensorID, .temperature, 21, previous: 19)
        await harness.change(Fix.sensorID, .temperature, 22)
        let fires = await harness.settle()
        #expect(fires.map { $0.event["previous_value"] } == [19, 21])

        let unknown = try await TriggerHarness.make(temperature: nil)
        try await unknown.register(Self.temperature("changed"))
        await unknown.change(Fix.sensorID, .temperature, 21)
        let first = try #require(await unknown.settle().first)
        #expect(first.event["previous_value"] == .null)
        #expect(first.event["device"]?["room"] == .null)
    }

    // MARK: - Reconcile

    @Test("reconcile emits exactly the differences missed while stopped")
    func reconcileEmitsDiffs() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(["device_id": .string(Fix.lampID.rawValue), "capability": "brightness"])
        try await harness.register(Self.temperature("changed"))
        try await harness.register(["device_id": .string(Fix.sensorID.rawValue), "capability": "motion"])
        await harness.source.stop()

        let observer = await harness.hub.events()
        await harness.change(Fix.lampID, .brightness, 70)
        await harness.change(Fix.sensorID, .temperature, 25)
        await harness.change(Fix.sensorID, .temperature, 20)
        _ = await firstEvent(in: observer, timeout: .seconds(1)) { event in
            if case .stateChanged(Fix.sensorID, .temperature, 20, _, _) = event {
                return true
            }
            return false
        }
        await harness.clock.advance(by: 30)
        await harness.source.start()
        await harness.source.reconcile()

        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["capability"] == "brightness")
        #expect(fires.first?.event["value"] == 70)
        #expect(fires.first?.event["previous_value"] == 40)
        #expect(fires.first?.event["changed_at"] == "2026-09-30T12:00:30Z")

        await harness.source.reconcile()
        #expect(await harness.settle().count == 1)
    }

    @Test("reconcile records a value it has never seen without firing")
    func reconcileSeedsUnknown() async throws {
        let harness = try await TriggerHarness.make(temperature: nil)
        try await harness.register(Self.temperature("changed"))
        await harness.source.stop()
        let observer = await harness.hub.events()
        await harness.change(Fix.sensorID, .temperature, 24)
        _ = await firstEvent(in: observer, timeout: .seconds(1)) { _ in true }
        await harness.source.start()
        await harness.source.reconcile()
        #expect(await harness.settle().isEmpty)
        await harness.change(Fix.sensorID, .temperature, 26)
        #expect(await harness.settle().first?.event["previous_value"] == 24)
    }

    @Test("stop cancels an open debounce window and start is idempotent")
    func stopCancelsWindow() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.temperature("changed", nil, ["debounce_ms": 100]))
        await harness.change(Fix.sensorID, .temperature, 21)
        await harness.waitForWindow(closingAt: Fix.t0.addingTimeInterval(0.1))
        await harness.source.stop()
        await harness.source.start()
        await harness.source.start()
        await harness.clock.advance(by: 1)
        #expect(await harness.settle().isEmpty)
    }
}
