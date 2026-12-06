// RunnerBehaviourTests — timeouts, cancellation, disabled actions, error mapping, records and return values
// (ADR 0023 §1–§4, §6).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Runner behaviour (ADR 0023)")
struct RunnerBehaviourTests {
    typealias Build = FlowBuilder

    @Test("An executor that never returns times out after the default 30 s of clock time (§3)")
    func timeout() async throws {
        let harness = RunnerHarness { $0.register(HangingExecutor(), for: .httpRequest) }
        let flow = Build.chain("hangs", [Build.action("fetch", .httpRequest), Build.transform("after", ["ok": true])])
        let id = try await harness.start(flow)
        await waitForSleeper(on: harness.clock, deadline: harness.at(30))
        await harness.clock.advance(by: 29)
        #expect(await harness.coordinator.outcome(of: id) == nil)
        await harness.clock.advance(by: 2)
        let outcome = try #require(await harness.coordinator.completion(of: id))
        let fetch = try #require(await harness.executions(id, "fetch").first)
        #expect(fetch.status == .failed)
        #expect(fetch.error == RunError(
            code: "timeout",
            message: "The action did not finish within 30 s.",
            action: "fetch"
        ))
        #expect(await harness.executions(id, "after").isEmpty)
        #expect(outcome.run.status == .failed)
        #expect(outcome.run.error?.code == "timeout")
    }

    @Test("timeout_seconds from config bounds the attempt; a non-positive value falls back to 30 s")
    func configuredTimeout() async throws {
        let harness = RunnerHarness { $0.register(HangingExecutor(), for: .httpRequest) }
        let short = Build.chain("short", [Build.action("fetch", .httpRequest, ["timeout_seconds": 1.5])])
        let id = try await harness.start(short)
        await waitForSleeper(on: harness.clock, deadline: harness.at(1.5))
        await harness.clock.advance(by: 1.5)
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.error?.message == "The action did not finish within 1.5 s.")

        let zero = Build.chain("zero", [Build.action("fetch", .httpRequest, ["timeout_seconds": 0])])
        let other = try await harness.start(zero)
        await waitForSleeper(on: harness.clock, deadline: harness.at(1.5 + 30))
        await harness.clock.advance(by: 30)
        #expect(try #require(await harness.coordinator.completion(of: other)).run.error?.code == "timeout")
    }

    @Test("cancelAll aborts a running run and a queued one (§4, app shutdown)")
    func cancelAll() async throws {
        let harness = RunnerHarness()
        let flow = try RunnerFixture.load("delay")
        let running = try await harness.start(flow)
        let queued = try await harness.start(flow)
        await waitForSleeper(on: harness.clock, deadline: harness.at(2))
        await harness.coordinator.cancelAll()
        let first = try #require(await harness.coordinator.completion(of: running))
        let second = try #require(await harness.coordinator.completion(of: queued))
        #expect(first.run.status == .aborted)
        #expect(second.run.status == .aborted)
        #expect(await harness.store.run(queued)?.status == .aborted)
    }

    @Test("Cancelling mid-delay marks the execution cancelled and the run aborted (§4)")
    func cancelMidDelay() async throws {
        let harness = RunnerHarness()
        let id = try await harness.start(RunnerFixture.load("delay"))
        await waitForSleeper(on: harness.clock, deadline: harness.at(2))
        await harness.coordinator.cancel(id)
        let outcome = try #require(await harness.coordinator.completion(of: id))
        let delay = try #require(await harness.executions(id, "wait_2s").first)
        #expect(delay.status == .cancelled)
        #expect(delay.error?.code == "cancelled")
        #expect(await harness.executions(id, "after_wait").isEmpty)
        #expect(outcome.run.status == .aborted)
        #expect(outcome.run.error?.code == "cancelled")
        #expect(await harness.store.run(id)?.status == .aborted)
    }

    @Test("Cancelling during a retry backoff aborts the run after the failed attempt")
    func cancelDuringBackoff() async throws {
        let harness = RunnerHarness { $0.register(FlakyExecutor(failures: 5), for: .deviceAction) }
        let id = try await harness.start(RunnerFixture.load("retry"))
        await waitForSleeper(on: harness.clock, deadline: harness.at(1))
        await harness.coordinator.cancel(id)
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(await harness.executions(id, "lamp_on").map(\.status) == [.failed])
        #expect(outcome.run.status == .aborted)
    }

    @Test("A disabled action has no execution row and passes its incoming event through")
    func disabledPassThrough() async throws {
        let harness = RunnerHarness()
        let flow = Build.chain("skips", [
            Build.transform("skipped", ["x": "never"], enabled: false),
            Build.transform("after", ["seen": "{{ skipped.x }}", "value": "{{ trigger.value }}"]),
        ])
        let outcome = try await harness.run(flow)
        let executions = await harness.executions(outcome.run.id)
        #expect(executions.map(\.actionSlug) == ["start", "after"])
        #expect(executions.last?.parentExecutionID == executions.first?.id)
        #expect(executions.last?.input == ["value": 75])
        #expect(executions.last?.output == ["seen": .null, "value": 75])
        #expect(outcome.run.status == .succeeded)
    }

    @Test("A disabled Condition forwards to both of its branches")
    func disabledCondition() async throws {
        let harness = RunnerHarness()
        let condition = Build.action(
            "check", .condition,
            ["rules": [["left": "1", "operator": "==", "right": "2"]]], enabled: false
        )
        var flow = Build.chain("both", [condition])
        flow.actions += [Build.transform("yes", [:]), Build.transform("no", [:])]
        flow.edges += [Edge(from: "check", port: .true, to: "yes"), Edge(from: "check", port: .false, to: "no")]
        let outcome = try await harness.run(flow)
        #expect(await harness.executions(outcome.run.id).map(\.actionSlug) == ["start", "yes", "no"])
    }

    @Test("Executor errors map to error codes (§3)", arguments: [
        (ThrowingExecutor(error: ActionError(code: "http_error", message: "502")), "http_error"),
        (ThrowingExecutor(error: CancellationError()), "cancelled"),
        (ThrowingExecutor(error: OpaqueError()), "executor_failed"),
    ])
    func errorMapping(executor: ThrowingExecutor, code: String) async throws {
        let harness = RunnerHarness { $0.register(executor, for: .httpRequest) }
        let outcome = try await harness.run(Build.chain("fails", [Build.action("fetch", .httpRequest)]))
        #expect(outcome.run.error?.code == code)
        #expect(outcome.run.error?.action == "fetch")
        #expect(outcome.run.status == .failed)
    }

    @Test("A template error fails with template_error and its position (§3)")
    func templateError() async throws {
        let harness = RunnerHarness()
        let flow = Build.chain("bad", [Build.transform("math", ["x": "{{ 1 / 0 }}"])])
        let outcome = try await harness.run(flow)
        let error = try #require(outcome.run.error)
        #expect(error.code == "template_error")
        #expect(error.message == "division by zero (at 3–8)")
    }

    @Test("A cycle in the graph is a run-time hard stop with flow_cycle (PRD §7.2 A8)")
    func graphCycle() async throws {
        let harness = RunnerHarness()
        var flow = Build.chain("loops", [Build.transform("one", [:]), Build.transform("two", [:])])
        flow.edges.append(Edge(from: "two", to: "one"))
        let outcome = try await harness.run(flow)
        #expect(await harness.executions(outcome.run.id).map(\.actionSlug) == ["start", "one", "two"])
        #expect(outcome.run.error == RunError(
            code: "flow_cycle", message: "The Flow loops back to one at run time.", action: "one"
        ))
    }

    @Test("stop ends the run: later siblings do not start (PRD §7 abort the Run)")
    func stopHaltsSiblings() async throws {
        let harness = RunnerHarness()
        var flow = Build.chain("halts", [Build.action("fetch", .httpRequest)])
        flow.actions.append(Build.transform("sibling", [:]))
        flow.edges.append(Edge(from: "start", to: "sibling"))
        let outcome = try await harness.run(flow)
        #expect(await harness.executions(outcome.run.id).map(\.actionSlug) == ["start", "fetch"])
        #expect(outcome.run.status == .failed)
    }

    @Test("Credentials are placeholders; flow, now and env roots are filled (ADR 0023 §2)")
    func contextRoots() async throws {
        let harness = RunnerHarness()
        let flow = Build.chain("roots", [Build.transform("probe", [
            "key": "{{ credentials.openweather_key }}",
            "missing": "{{ credentials.nope }}",
            "flow": "{{ flow }}",
            "sunset": "{{ env.sunset }}",
        ])])
        let outcome = try await harness.run(flow)
        let output = try #require(await harness.output(outcome.run.id, "probe"))
        let key = try #require(output["key"]?.stringValue)
        #expect(key.hasPrefix("$credential:"))
        #expect(key.hasSuffix(":openweather_key"))
        #expect(key.count == "$credential:".count + CredentialPlaceholder.nonceLength + ":openweather_key".count)
        #expect(CredentialPlaceholder.name(in: .string(key)) == "openweather_key")
        #expect(output["missing"] == .null)
        let again = try await harness.run(flow)
        let next = try #require(await harness.output(again.run.id, "probe"))
        #expect(next["key"] != output["key"], "each run mints its own nonce (ADR 0023 §2, 2026-11-15)")
        #expect(output["flow"] == [
            "name": "roots",
            "slug": "roots",
            "home": .null,
            "home_id": .null,
            "run_id": .string(outcome.run.id.description),
            "started_at": .string(RunTime.iso(RunnerHarness.t0)),
        ])
        #expect(output["sunset"] == "2026-09-30T18:40:00-05:00")
    }

    @Test("returnValue: the return_action's last completion, else the last completed execution (PRD §7.2 A8)")
    func returnValues() async throws {
        let harness = RunnerHarness()
        var fanIn = try RunnerFixture.load("fan-in")
        fanIn.returnAction = "alert"
        let marked = try await harness.run(fanIn)
        #expect(marked.returnValue?["body"] == "right")

        fanIn.returnAction = "left"
        #expect(try await harness.run(fanIn).returnValue == ["side": "left", "value": 75])

        let unmarked = try await harness.run(RunnerFixture.load("condition-branches"))
        #expect(unmarked.returnValue == ["branch": "true", "value": 75])

        let triggerOnly = Flow(slug: "only", name: "Only", actions: [Build.trigger()])
        #expect(try await harness.run(triggerOnly).returnValue == ["value": 75])

        let failed = try await harness.run(RunnerFixture.load("error-port"))
        #expect(failed.returnValue?["body"] != nil)
        var neverRan = try RunnerFixture.load("error-port")
        neverRan.returnAction = "on_success"
        #expect(try await harness.run(neverRan).returnValue == nil)
    }
}

/// Holds the coordinator for an executor registered before the coordinator exists.
actor CoordinatorBox {
    var coordinator: RunCoordinator?

    func set(_ coordinator: RunCoordinator) {
        self.coordinator = coordinator
    }
}

/// Cancels its own run, then returns normally.
struct SelfCancellingExecutor: ActionExecutor {
    let box: CoordinatorBox

    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        await box.coordinator?.cancel(input.run.id)
        return ExecutionResult(output: ["cancelled_self": true])
    }
}

@Suite("Runner edge cases (ADR 0023 §3–§4)")
struct RunnerEdgeCaseTests {
    typealias Build = FlowBuilder

    @Test("Exponential backoff sleeps 1, 2, 4 s between attempts and caps at 60 s")
    func exponentialBackoff() async throws {
        let harness = RunnerHarness { $0.register(FlakyExecutor(failures: 3), for: .deviceAction) }
        let lamp = Build.action("lamp", .deviceAction, ["on_error": "retry", "retry": ["count": 3]])
        let id = try await harness.start(Build.chain("expo", [lamp]))
        for second in [1.0, 3, 7] {
            await waitForSleeper(on: harness.clock, deadline: harness.at(second))
            await harness.clock.advance(to: harness.at(second))
        }
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(await harness.executions(id, "lamp").map(\.startedAt) == [0, 1, 3, 7].map(harness.at))
        #expect(outcome.run.status == .succeeded)
        #expect((1 ... 9).map { RunExecution.backoff(.exponential, after: $0) } == [1, 2, 4, 8, 16, 32, 60, 60, 60])
        #expect(RunExecution.backoff(.fixed, after: 5) == 1)
    }

    @Test("A run cancelled while an executor returns normally stops before the next execution")
    func cancelledBetweenExecutions() async throws {
        let box = CoordinatorBox()
        let harness = RunnerHarness { $0.register(SelfCancellingExecutor(box: box), for: .notify) }
        await box.set(harness.coordinator)
        let flow = Build.chain("halt", [Build.action("stopper", .notify), Build.transform("after", [:])])
        let outcome = try await harness.run(flow)
        // The executor's result and the cancelled timeout sleeper race; either way nothing further runs.
        let status = try #require(await harness.executions(outcome.run.id, "stopper").first?.status)
        #expect([.succeeded, .cancelled].contains(status))
        #expect(await harness.executions(outcome.run.id, "after").isEmpty)
        #expect(outcome.run.status == .aborted)
    }

    @Test("Delay is exempt from timeout_seconds: a 5m delay with the default 30 s completes (PRD §7.2 A5)")
    func delayIgnoresTimeout() async throws {
        let harness = RunnerHarness { $0.register(HangingExecutor(), for: .httpRequest) }
        let flow = Build.chain(
            "long",
            [Build.action("wait", .delay, ["duration": "5m"]), Build.transform("after", [:])]
        )
        let id = try await harness.start(flow)
        await waitForSleeper(on: harness.clock, deadline: harness.at(300))
        #expect(await harness.clock.sleeperDeadlines == [harness.at(300)])
        await harness.clock.advance(by: 31)
        #expect(await harness.coordinator.outcome(of: id) == nil)
        await harness.clock.advance(to: harness.at(300))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.output(id, "wait")?["delayed_ms"] == 300_000)

        let hangs = Build.chain("hangs", [Build.action("fetch", .httpRequest)])
        let other = try await harness.start(hangs)
        await waitForSleeper(on: harness.clock, deadline: harness.at(330))
        await harness.clock.advance(by: 30)
        #expect(try #require(await harness.coordinator.completion(of: other)).run.error?.code == "timeout")
    }

    @Test("Run Command is exempt from the runner's timeout race: a 40 s script without timeout_seconds completes")
    func runCommandBoundsItsOwnTime() async throws {
        let clock = ManualClock(now: RunnerHarness.t0)
        let harness = RunnerHarness(clock: clock) {
            $0.register(ClockSleepingExecutor(clock: clock, seconds: 40), for: .runCommand)
        }
        let flow = Build.chain("speed", [Build.action("speed_test", .runCommand, ["command": "ookla_speedtest"])])
        let id = try await harness.start(flow)
        await waitForSleeper(on: clock, deadline: harness.at(40))
        // Only the executor's own sleep is pending: the runner set no 30 s deadline.
        #expect(await clock.sleeperDeadlines == [harness.at(40)])
        await clock.advance(by: 31)
        #expect(await harness.coordinator.outcome(of: id) == nil)
        await clock.advance(to: harness.at(40))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.output(id, "speed_test")?["slept"] == 40)
        #expect(ActionType.runCommand.boundsOwnTime && ActionType.delay.boundsOwnTime)
        #expect(!ActionType.httpRequest.boundsOwnTime)
    }

    @Test("The coordinator keeps the latest 512 completed outcomes and forgets the oldest")
    func outcomeCache() async throws {
        let harness = RunnerHarness()
        let flow = Flow(slug: "tiny", name: "Tiny", actions: [Build.trigger()])
        var ids: [RunID] = []
        for _ in 0 ... RunCoordinator.maxRetainedOutcomes {
            try await ids.append(harness.run(flow).run.id)
        }
        #expect(ids.count == 513)
        #expect(await harness.coordinator.outcome(of: ids[0]) == nil)
        #expect(await harness.coordinator.completion(of: ids[0]) == nil)
        for id in ids.dropFirst() {
            #expect(await harness.coordinator.outcome(of: id) != nil)
        }
        #expect(await harness.store.run(ids[0])?.status == .succeeded)
    }

    @Test("Execution ids wrap a UUID and describe themselves as it; the flow provider looks up and removes")
    func identifiersAndProvider() async {
        let uuid = UUID()
        #expect(ExecutionID(uuid: uuid).description == uuid.uuidString)
        let flow = Flow(slug: "known", name: "Known")
        let provider = InMemoryFlowProvider([flow])
        #expect(await provider.flow(id: flow.id) == flow)
        #expect(await provider.flow(slug: "known") == flow)
        await provider.remove(id: flow.id)
        #expect(await provider.flow(id: flow.id) == nil)
        #expect(await provider.flow(slug: "known") == nil)
    }
}
