// SendToFlowExecutorTests — A8 Send to Flow bounds and modes (PRD §7.2 A8; ADR 0006; ADR 0023 §4; D-32).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Send to Flow (ADR 0006, ADR 0023 §4)")
struct SendToFlowExecutorTests {
    typealias Build = FlowBuilder

    /// `f0 → f1 → … → f<count-1>`, each calling the next with `wait`; the last has only a trigger.
    static func waitChain(_ count: Int) -> [Flow] {
        (0 ..< count).map { index in
            let slug = Slug(rawValue: "f\(index)") ?? "f"
            guard index < count - 1 else { return Build.chain(slug, []) }
            return Build.chain(slug, [Build.sendToFlow("call", target: "f\(index + 1)")])
        }
    }

    static func failure(_ harness: RunnerHarness, _ outcome: RunOutcome) async -> RunError? {
        await harness.executions(outcome.run.id, "call").last?.error
    }

    @Test("A chain eight deep succeeds; the ninth level fails with flow_depth_exceeded")
    func depth() async throws {
        let harness = RunnerHarness()
        let okay = Self.waitChain(9)
        for flow in okay {
            await harness.flows.add(flow)
        }
        let outcome = try await harness.run(okay[0])
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.store.runs.map(\.depth).sorted() == Array(0 ... 8))

        let deep = RunnerHarness()
        let tooDeep = Self.waitChain(10)
        for flow in tooDeep {
            await deep.flows.add(flow)
        }
        let failed = try await deep.run(tooDeep[0])
        #expect(failed.run.status == .failed)
        #expect(failed.run.error?.code == "flow_failed")
        let deepest = try #require(await deep.store.runs.first { $0.depth == 8 })
        #expect(await deep.executions(deepest.id, "call").first?.error?.code == "flow_depth_exceeded")
        #expect(await deep.store.runs.count == 9)
    }

    @Test("A Flow waiting for itself is flow_cycle")
    func selfWait() async throws {
        let harness = RunnerHarness()
        let flow = Build.chain("me", [Build.sendToFlow("call", target: "me")])
        await harness.flows.add(flow)
        let outcome = try await harness.run(flow)
        #expect(await Self.failure(harness, outcome) == RunError(
            code: "flow_cycle", message: "A Flow cannot wait for itself (me).", action: "call"
        ))
        #expect(outcome.run.status == .failed)
    }

    @Test("A waits for B waits for A: B's call is flow_cycle, and A sees flow_failed")
    func waitCycle() async throws {
        let harness = RunnerHarness()
        let first = Build.chain("aa", [Build.sendToFlow("call", target: "bb")])
        let second = Build.chain("bb", [Build.sendToFlow("call", target: "aa")])
        await harness.flows.add(first)
        await harness.flows.add(second)
        let outcome = try await harness.run(first)
        let child = try #require(await harness.store.runs.first { $0.flowID == second.id })
        #expect(await harness.executions(child.id, "call").first?.error?.code == "flow_cycle")
        #expect(await Self.failure(harness, outcome)?.code == "flow_failed")
        #expect(await Self.failure(harness, outcome)?.message == "The Flow bb ended failed (flow_cycle).")
    }

    @Test("fire_and_forget into the caller is not a cycle; A waits B, B fires A back")
    func fireAndForgetBack() async throws {
        let harness = RunnerHarness()
        let first = Build.chain("aa", [Build.sendToFlow("call", target: "bb")])
        let second = Build.chain("bb", [Build.sendToFlow("call", target: "cc", mode: "fire_and_forget")])
        let third = Build.chain("cc", [Build.transform("done", ["from": "{{ trigger.from }}"])])
        for flow in [first, second, third] {
            await harness.flows.add(flow)
        }
        let outcome = try await harness.run(first)
        #expect(outcome.run.status == .succeeded)
        let emitted = try #require(await harness.output(outcome.run.id, "call")?["run_id"]?.stringValue)
        let firedID = try RunID(uuid: #require(UUID(uuidString: emitted)))
        let fired = try #require(await harness.coordinator.completion(of: firedID))
        #expect(fired.returnValue == ["from": "bb"])
        #expect(fired.run.depth == 2)
    }

    @Test("Unknown target, target with no enabled trigger, invalid config")
    func startErrors() async throws {
        let harness = RunnerHarness()
        let dormant = Flow(slug: "dormant", name: "Dormant", actions: [Build.trigger(enabled: false)])
        await harness.flows.add(dormant)
        let missing = try await harness.run(Build.chain("one", [Build.sendToFlow("call", target: "nowhere")]))
        #expect(await Self.failure(harness, missing)?.code == "flow_not_found")
        let badSlug = try await harness.run(Build.chain("two", [Build.sendToFlow("call", target: "Not A Slug")]))
        #expect(await Self.failure(harness, badSlug)?.code == "flow_not_found")
        let noTrigger = try await harness.run(Build.chain("three", [Build.sendToFlow("call", target: "dormant")]))
        #expect(await Self.failure(harness, noTrigger) == RunError(
            code: "flow_no_trigger",
            message: "The Flow dormant has no enabled trigger to receive the payload.",
            action: "call"
        ))
        let invalid = try await harness.run(Build.chain("four", [Build.action("call", .sendToFlow)]))
        #expect(await Self.failure(harness, invalid)?.code == "invalid_config")
        #expect(await Self.failure(harness, invalid)?.message.contains("target_flow") == true)
    }

    @Test("Every enabled trigger of the target receives the payload; the wait returns null without output")
    func multipleTriggers() async throws {
        let harness = RunnerHarness()
        var target = Flow(slug: "multi", name: "Multi", actions: [
            Build.trigger("one"), Build.trigger("two"), Build.trigger("off", enabled: false),
        ])
        target.returnAction = "missing"
        await harness.flows.add(target)
        let outcome = try await harness.run(Build.chain("caller", [Build.sendToFlow("call", target: "multi")]))
        #expect(await harness.output(outcome.run.id, "call") == .null)
        let child = try #require(await harness.store.runs.first { $0.flowID == target.id })
        #expect(await harness.executions(child.id).map(\.actionSlug) == ["one", "two"])
        #expect(await harness.executions(child.id).map(\.output) == [["from": "caller"], ["from": "caller"]])
    }

    @Test("A wait past timeout_seconds cancels the child and fails with timeout; the slot is released while waiting")
    func waitTimeout() async throws {
        let gate = Gate()
        let probe = Probe()
        let harness = RunnerHarness(maxConcurrentRuns: 1) {
            $0.register(BlockingExecutor(gate: gate, probe: probe), for: .notify)
        }
        let child = Build.chain("slow", [Build.action("hold", .notify)])
        await harness.flows.add(child)
        let parent = Build.chain("caller", [Build.sendToFlow("call", target: "slow", timeout: 5)])
        let id = try await harness.start(parent)
        await probe.waitFor(count: 1)
        await waitForSleeper(on: harness.clock, deadline: harness.at(5))
        await harness.clock.advance(by: 5)
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.error?.code == "timeout")
        let childRun = try #require(await harness.store.runs.first { $0.flowID == child.id })
        let childOutcome = try #require(await harness.coordinator.completion(of: childRun.id))
        #expect(childOutcome.run.status == .aborted)
        #expect(await harness.executions(childRun.id, "hold").first?.status == .cancelled)
        #expect(await harness.coordinator.runningCount == 0)
    }

    @Test("Cancelling a waiting parent cancels its child")
    func cancelParent() async throws {
        let gate = Gate()
        let probe = Probe()
        let harness = RunnerHarness { $0.register(BlockingExecutor(gate: gate, probe: probe), for: .notify) }
        let child = Build.chain("slow", [Build.action("hold", .notify)])
        await harness.flows.add(child)
        let id = try await harness.start(Build.chain("caller", [Build.sendToFlow("call", target: "slow")]))
        await probe.waitFor(count: 1)
        await harness.coordinator.cancel(id)
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .aborted)
        #expect(await harness.executions(id, "call").first?.status == .cancelled)
        let childRun = try #require(await harness.store.runs.first { $0.flowID == child.id })
        #expect(await harness.coordinator.completion(of: childRun.id)?.run.status == .aborted)
    }

    @Test("A caller-registered send_to_flow executor replaces the built-in one")
    func customExecutor() async throws {
        let harness = RunnerHarness { $0.register(EchoExecutor(), for: .sendToFlow) }
        let outcome = try await harness.run(Build.chain("caller", [Build.sendToFlow("call", target: "nowhere")]))
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.output(outcome.run.id, "call")?["input"] == ["value": 75])
    }
}
