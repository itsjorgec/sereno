// TransformDelayExecutorTests — A4 Transform and A5 Delay (PRD §7.2 A4, A5; ADR 0024 clocks).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Transform executor (PRD §7.2 A4)")
struct TransformExecutorTests {
    static let context: [String: JSONValue] = [
        "fetch": ["body": ["main": ["temp": 21.5], "items": [["id": 1], ["id": 2]]]],
        "trigger": ["value": 75],
    ]

    @Test("build renders every template string and keeps other values")
    func build() async throws {
        let input = ExecutorInput.make(.transform, [
            "mode": "build",
            "template": ["temp": "{{ fetch.body.main.temp }}", "label": "at {{ trigger.value }}", "fixed": [1, true]],
        ], context: Self.context)
        let result = try await TransformExecutor().execute(input)
        #expect(result.output == ["temp": 21.5, "label": "at 75", "fixed": [1, true]])
        #expect(result.port == .default)
    }

    @Test("extract emits the typed value of the expression")
    func extract() async throws {
        let input = ExecutorInput.make(
            .transform,
            ["mode": "extract", "template": "{{ fetch.body.items | count }}"],
            context: Self.context
        )
        #expect(try await TransformExecutor().execute(input).output == 2)
    }

    @Test("pick keys each value by the path's last segment; a later collision wins")
    func pick() async throws {
        let input = ExecutorInput.make(.transform, [
            "mode": "pick",
            "template": ["fetch.body.main.temp", "trigger.value", "fetch.body.items[0]", "trigger.value"],
        ], context: Self.context)
        #expect(try await TransformExecutor().execute(input).output == [
            "temp": 21.5, "value": 75, "items": ["id": 1],
        ])
    }

    @Test("pick key rule", arguments: [
        ("a.b.c", "c"), ("items[0]", "items"), ("x", "x"), (" a.b ", "b"), ("[0]", "[0]"),
    ])
    func pickKey(path: String, key: String) {
        #expect(TransformExecutor.key(for: path) == key)
    }

    @Test("An invalid config is invalid_config")
    func invalid() async throws {
        let input = ExecutorInput.make(.transform, ["mode": "pick", "template": []])
        await #expect(throws: ActionError.self) { try await TransformExecutor().execute(input) }
    }
}

@Suite("Delay executor (PRD §7.2 A5)")
struct DelayExecutorTests {
    static func delay(
        _ config: [String: JSONValue],
        context: [String: JSONValue] = [:],
        until seconds: TimeInterval
    ) async throws -> JSONValue {
        let clock = ManualClock(now: RunnerHarness.t0)
        let task = Task { try await DelayExecutor(clock: clock).execute(ExecutorInput.make(
            .delay,
            config,
            context: context
        )) }
        let deadline = RunnerHarness.t0.addingTimeInterval(seconds)
        if seconds > 0 {
            await waitForSleeper(on: clock, deadline: deadline)
            await clock.advance(to: deadline)
        }
        return try await value(of: task, "the delay to resume").output
    }

    @Test("A literal duration sleeps on the clock and reports delayed_ms and resumed_at")
    func literal() async throws {
        let output = try await Self.delay(["duration": "1m30s"], until: 90)
        #expect(output == ["delayed_ms": 90000, "resumed_at": .string(RunTime.iso(RunnerHarness.t0 + 90))])
    }

    @Test("A templated duration renders to a duration string or a number of seconds")
    func templated() async throws {
        let context: [String: JSONValue] = ["trigger": ["wait": "5m", "seconds": 3]]
        #expect(try await Self.delay(["duration": "{{ trigger.wait }}"], context: context, until: 300)["delayed_ms"]
            == 300_000)
        #expect(try await Self.delay(["duration": "{{ trigger.seconds }}"], context: context, until: 3)["delayed_ms"]
            == 3000)
    }

    @Test("until sleeps to the instant; a past instant resumes at once")
    func until() async throws {
        let target = RunTime.iso(RunnerHarness.t0 + 60)
        #expect(try await Self.delay(["until": .string(target)], until: 60)["delayed_ms"] == 60000)
        let context: [String: JSONValue] = ["trigger": ["at": .string(target)]]
        #expect(try await Self.delay(["until": "{{ trigger.at }}"], context: context, until: 60)["delayed_ms"] == 60000)
        let past = RunTime.iso(RunnerHarness.t0 - 60)
        #expect(try await Self.delay(["until": .string(past)], until: 0)["delayed_ms"] == 0)
    }

    @Test("A duration or until that renders to nonsense is invalid_config", arguments: [
        ["duration": "{{ trigger.bad }}"] as [String: JSONValue],
        ["until": "{{ trigger.bad }}"],
        ["until": "{{ trigger.number }}"],
    ])
    func invalidRendered(config: [String: JSONValue]) async throws {
        let clock = ManualClock(now: RunnerHarness.t0)
        let input = ExecutorInput.make(.delay, config, context: ["trigger": ["bad": "soon", "number": 5]])
        do {
            _ = try await DelayExecutor(clock: clock).execute(input)
            Issue.record("expected invalid_config")
        } catch let error as ActionError {
            #expect(error.code == "invalid_config")
        }
    }

    @Test("A missing duration is invalid_config; cancellation ends the sleep")
    func missingAndCancelled() async throws {
        let clock = ManualClock(now: RunnerHarness.t0)
        await #expect(throws: ActionError.self) {
            try await DelayExecutor(clock: clock).execute(ExecutorInput.make(.delay, [:]))
        }
        let task = Task { try await DelayExecutor(clock: clock).execute(ExecutorInput.make(.delay, ["duration": 10])) }
        await waitForSleeper(on: clock, deadline: RunnerHarness.t0 + 10)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await value(of: task, "the cancelled delay") }
    }
}
