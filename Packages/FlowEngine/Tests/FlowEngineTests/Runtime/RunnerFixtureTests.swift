// RunnerFixtureTests — every `Fixtures/runner/*.flow.json` run with the behaviour its `notes` state
// (ADR 0023 §1–§4).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Runner fixtures (ADR 0023)")
struct RunnerFixtureTests {
    @Test("Every runner fixture loads with its actions and edges", arguments: RunnerFixture.allNames)
    func fixturesLoad(name: String) throws {
        let flow = try RunnerFixture.load(name)
        #expect(!flow.actions.isEmpty)
        #expect(!flow.edges.isEmpty)
        #expect(flow.graph.triggers.count == 1)
    }

    @Test("fan-out: three sibling executions with the trigger execution as parent (§1)")
    func fanOut() async throws {
        let harness = RunnerHarness()
        let outcome = try await harness.run(RunnerFixture.load("fan-out"))
        let executions = await harness.executions(outcome.run.id)
        #expect(outcome.run.status == .succeeded)
        #expect(executions.count == 4)
        let trigger = try #require(executions.first)
        #expect(trigger.actionSlug == "sensor_reading")
        #expect(trigger.parentExecutionID == nil)
        #expect(trigger.output == ["value": 75])
        let branches = executions.dropFirst()
        #expect(branches.map(\.actionSlug) == ["branch_a", "branch_b", "branch_c"])
        #expect(branches.allSatisfy { $0.parentExecutionID == trigger.id && $0.port == .default })
        #expect(branches.first?.output == ["label": "a", "value": 75])
        #expect(outcome.returnValue == ["label": "c", "value": 75])
    }

    @Test("fan-in: the target runs once per arriving event and sees only its own branch (§1)")
    func fanIn() async throws {
        let harness = RunnerHarness()
        let outcome = try await harness.run(RunnerFixture.load("fan-in"))
        let alerts = await harness.executions(outcome.run.id, "alert")
        let left = await harness.executions(outcome.run.id, "left").first
        let right = await harness.executions(outcome.run.id, "right").first
        #expect(alerts.count == 2)
        #expect(alerts.map { $0.output?["body"] } == ["left", "right"])
        #expect(alerts.map(\.parentExecutionID) == [left?.id, right?.id])
        #expect(outcome.run.status == .succeeded)
    }

    @Test("condition-branches: 75 leaves on true only, 60 on false only (PRD §7.2 A3)")
    func conditionBranches() async throws {
        let harness = RunnerHarness()
        let flow = try RunnerFixture.load("condition-branches")
        let hot = try await harness.run(flow, event: ["value": 75])
        let cool = try await harness.run(flow, event: ["value": 60])
        #expect(await harness.executions(hot.run.id).map(\.actionSlug) == ["sensor_reading", "is_hot", "when_hot"])
        #expect(await harness.executions(cool.run.id).map(\.actionSlug) == ["sensor_reading", "is_hot", "when_cool"])
        #expect(await harness.executions(hot.run.id, "when_hot").first?.port == .true)
        #expect(await harness.executions(cool.run.id, "when_cool").first?.port == .false)
        #expect(await harness.output(hot.run.id, "is_hot") == [
            "result": true,
            "rules": [["left_value": 75, "right_value": 70, "passed": true]],
        ])
        #expect(await harness.output(cool.run.id, "when_cool") == ["branch": "false", "value": 60])
    }

    @Test("error-port (stop): the error successor runs, default does not, the run fails (§3)")
    func errorPortStop() async throws {
        let harness = RunnerHarness()
        let outcome = try await harness.run(RunnerFixture.load("error-port"))
        let id = outcome.run.id
        let fetch = try #require(await harness.executions(id, "fetch_weather").first)
        let failure = await harness.executions(id, "on_failure")
        #expect(fetch.status == .failed)
        #expect(fetch.error?.code == "executor_unavailable")
        #expect(fetch.error?.action == "fetch_weather")
        #expect(failure.count == 1)
        #expect(failure.first?.input == fetch.error?.event)
        #expect(failure.first?.port == .error)
        #expect(failure.first?.parentExecutionID == fetch.id)
        let body = failure.first?.output?["body"]?.stringValue ?? ""
        #expect(body.hasPrefix("Weather fetch failed: No executor"))
        #expect(await harness.executions(id, "on_success").isEmpty)
        #expect(outcome.run.status == .failed)
        #expect(outcome.run.error?.code == "executor_unavailable")
    }

    @Test("error-continue: both the error and default successors run; the run succeeds (§3)")
    func errorContinue() async throws {
        let harness = RunnerHarness()
        let outcome = try await harness.run(RunnerFixture.load("error-continue"))
        let id = outcome.run.id
        let fetch = try #require(await harness.executions(id, "fetch_weather").first)
        let success = await harness.executions(id, "on_success")
        #expect(await harness.executions(id, "on_failure").count == 1)
        #expect(success.count == 1)
        #expect(success.first?.input == fetch.error?.event)
        #expect(success.first?.port == .default)
        #expect(success.first?.output == ["ok": true])
        #expect(outcome.run.status == .succeeded)
        #expect(outcome.run.error == nil)
    }

    @Test("retry: attempts 1–3 with a fixed 1 s backoff on the clock, then the successor (§3)")
    func retry() async throws {
        let harness = RunnerHarness { $0.register(FlakyExecutor(failures: 2), for: .deviceAction) }
        let id = try await harness.start(RunnerFixture.load("retry"))
        await waitForSleeper(on: harness.clock, deadline: harness.at(1))
        await harness.clock.advance(to: harness.at(1))
        await waitForSleeper(on: harness.clock, deadline: harness.at(2))
        await harness.clock.advance(to: harness.at(2))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        let attempts = await harness.executions(id, "lamp_on")
        #expect(attempts.map(\.attempt) == [1, 2, 3])
        #expect(attempts.map(\.status) == [.failed, .failed, .succeeded])
        #expect(attempts.map(\.startedAt) == [harness.at(0), harness.at(1), harness.at(2)])
        #expect(Set(attempts.map(\.parentExecutionID)).count == 1)
        let after = await harness.executions(id, "after_lamp")
        #expect(after.count == 1)
        #expect(after.first?.parentExecutionID == attempts.last?.id)
        #expect(after.first?.output == ["confirmed": 60])
        #expect(outcome.run.status == .succeeded)
    }

    @Test("retry exhausted: three failed attempts and the run fails (§3)")
    func retryExhausted() async throws {
        let harness = RunnerHarness { $0.register(FlakyExecutor(failures: 5), for: .deviceAction) }
        let id = try await harness.start(RunnerFixture.load("retry"))
        for second in 1 ... 2 {
            await waitForSleeper(on: harness.clock, deadline: harness.at(Double(second)))
            await harness.clock.advance(to: harness.at(Double(second)))
        }
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(await harness.executions(id, "lamp_on").map(\.status) == [.failed, .failed, .failed])
        #expect(await harness.executions(id, "after_lamp").isEmpty)
        #expect(outcome.run.status == .failed)
        #expect(outcome.run.error?.code == "device_unreachable")
    }

    @Test("send-to-flow (wait): the parent receives the child's return_action output (§4)")
    func sendToFlowWait() async throws {
        let harness = RunnerHarness()
        let child = try RunnerFixture.load("send-to-flow-child")
        await harness.flows.add(child)
        let outcome = try await harness.run(RunnerFixture.load("send-to-flow"))
        let id = outcome.run.id
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.output(id, "call_child") == ["reading": 75])
        #expect(await harness.output(id, "use_result") == ["child_reading": 75])
        let childRun = try #require(await harness.store.runs.first { $0.flowID == child.id })
        #expect(childRun.parentRunID == id)
        #expect(childRun.depth == 1)
        #expect(childRun.triggerActionID == nil)
        #expect(childRun.status == .succeeded)
        let childExecutions = await harness.executions(childRun.id)
        #expect(childExecutions.map(\.actionSlug) == ["start", "prepare", "summarize"])
        #expect(childExecutions.first?.output == ["reading": 75])
        #expect(await harness.coordinator.outcome(of: childRun.id)?.returnValue == ["reading": 75])
    }

    @Test("send-to-flow (fire_and_forget): emits the child's run id at once (§4)")
    func sendToFlowFireAndForget() async throws {
        let harness = RunnerHarness()
        let child = try RunnerFixture.load("send-to-flow-child")
        await harness.flows.add(child)
        var parent = try RunnerFixture.load("send-to-flow")
        parent.actions[1].config["mode"] = "fire_and_forget"
        let outcome = try await harness.run(parent)
        let emitted = try #require(await harness.output(outcome.run.id, "call_child")?["run_id"]?.stringValue)
        let childID = try RunID(uuid: #require(UUID(uuidString: emitted)))
        let childOutcome = try #require(await harness.coordinator.completion(of: childID))
        #expect(childOutcome.run.flowID == child.id)
        #expect(childOutcome.run.parentRunID == outcome.run.id)
        #expect(childOutcome.returnValue == ["reading": 75])
        #expect(outcome.run.status == .succeeded)
    }

    @Test("delay: the successor waits for 2 s of virtual time and sees delayed_ms 2000")
    func delay() async throws {
        let harness = RunnerHarness()
        let id = try await harness.start(RunnerFixture.load("delay"))
        await waitForSleeper(on: harness.clock, deadline: harness.at(2))
        #expect(await harness.executions(id, "after_wait").isEmpty)
        await harness.clock.advance(by: 1.999)
        #expect(await harness.executions(id, "after_wait").isEmpty)
        await harness.clock.advance(to: harness.at(2))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(await harness.output(id, "wait_2s") == [
            "delayed_ms": 2000,
            "resumed_at": .string(RunTime.iso(harness.at(2))),
        ])
        #expect(await harness.output(id, "after_wait") == ["waited": 2000])
        #expect(await harness.executions(id, "after_wait").first?.startedAt == harness.at(2))
        #expect(outcome.run.status == .succeeded)
    }

    @Test("template-context: every root resolves, off-path is null (PRD §6.1, ADR 0023 §2)")
    func templateContext() async throws {
        let harness = RunnerHarness()
        let flow = try RunnerFixture.load("template-context")
        let outcome = try await harness.run(flow)
        let output = try #require(await harness.output(outcome.run.id, "b"))
        #expect(output == [
            "from_a": "from_a",
            "trigger_value": 75,
            "flow_slug": "runner_template_context",
            "now": .string(RunTime.iso(RunnerHarness.t0)),
            "timezone": "America/Chicago",
            "off_path": .null,
        ])
        #expect(await harness.executions(outcome.run.id).map(\.actionSlug) == [
            "sensor_reading", "a", "b", "other_branch",
        ])
    }
}
