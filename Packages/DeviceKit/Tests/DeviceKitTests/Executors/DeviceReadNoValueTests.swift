// DeviceReadNoValueTests — a `get` whose read returns no value is a failed reading (`no_value`), never a success with
// `value: null` and `error: null` (ADR 0033 §2, owner 2026-11-05: a reading is a value, or null with an error).

import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("DeviceActionExecutor get without a value", .timeLimit(.minutes(1)))
struct DeviceReadNoValueTests {
    typealias Fix = ExecutorFixture

    /// A connected hub over one dimmer that has never reported a brightness: its read returns `null`.
    static func hub() async -> DeviceHub {
        let dimmer = makeDevice(
            id: Fix.quietID, name: "Dimmer", room: "Den", capabilities: [.onOff, .brightness], state: ["on_off": true]
        )
        let hub = DeviceHub()
        await hub.register(ScriptedBackend(device: dimmer, mode: .silent))
        await hub.connectAll()
        return hub
    }

    static func get(_ devices: [String: JSONValue]) -> [String: JSONValue] {
        devices.merging(["mode": "get", "capability": "brightness"]) { $1 }
    }

    @Test("single form: a read with no value fails the action with no_value")
    func singleFails() async {
        let executor = await DeviceActionExecutor(hub: Self.hub(), clock: ManualClock(now: Fix.t0))
        await DeviceActionExecutorTests.expectError(
            DeviceActionExecutor.Code.noValue, executor, Self.get(["device_id": .string(Fix.quietID.rawValue)])
        )
    }

    @Test("list form: a read with no value is a failed reading, counted in failed_count")
    func listCountsFailed() async throws {
        let executor = await DeviceActionExecutor(hub: Self.hub(), clock: ManualClock(now: Fix.t0))
        let result = try await executor.execute(Fix.input(Self.get(["device_ids": [.string(Fix.quietID.rawValue)]])))
        let output = try #require(result.output)
        #expect(output["count"] == 1)
        #expect(output["failed_count"] == 1)
        let reading = try #require(output["readings"]?.arrayValue?.first)
        #expect(reading["value"] == .null)
        #expect(reading["value_text"] == .null)
        #expect(reading["error"] == [
            "code": "no_value", "message": "The device has no value for this capability.",
        ])
    }

    @Test("readingOutcome: a value is a success, null is no_value")
    func outcomeRule() throws {
        #expect(try DeviceActionExecutor.readingOutcome(40).get() == 40)
        guard case let .failure(error) = DeviceActionExecutor.readingOutcome(.null) else {
            Issue.record("null must fail")
            return
        }
        #expect(error.code == "no_value")
    }
}
