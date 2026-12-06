// ApprovalResumeEdgeTests — resume races, slots, retries and stale waits (ADR 0040 §3, QA wave 1).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Approval resume edges (ADR 0040 §3)")
struct ApprovalResumeEdgeTests {
    typealias Build = FlowBuilder
    typealias Approval = ApprovalRunTests

    @Test("An answer for another execution is refused and changes nothing")
    func wrongExecution() async throws {
        let harness = Approval.harness()
        let id = try await Approval.startAndPause(harness, Approval.branching())
        do {
            try await harness.coordinator.resume(
                runID: id, decision: Approval.decision(.approved, at: harness), executionID: ExecutionID()
            )
            Issue.record("expected run_not_waiting")
        } catch let error as ActionError {
            #expect(error.code == "run_not_waiting")
        }
        #expect(await harness.store.run(id)?.status == .waiting)
        let ask = try #require(await harness.executions(id, "ask").first)
        try await harness.coordinator.resume(
            runID: id, decision: Approval.decision(.denied, at: harness), executionID: ask.id
        )
        #expect(await harness.coordinator.completion(of: id)?.run.status == .succeeded)
        #expect(await harness.executions(id).map(\.actionSlug) == ["start", "ask", "no", "sibling"])
    }

    @Test("Two answers and a cancel racing: at most one resumes, the branch runs at most once")
    func racingAnswers() async throws {
        let harness = Approval.harness()
        let id = try await Approval.startAndPause(harness, Approval.branching())
        async let first: Bool = await (try? harness.coordinator.resume(
            runID: id,
            decision: Approval.decision(.approved, at: harness)
        ))
            != nil
        async let second: Bool = await (try? harness.coordinator.resume(
            runID: id,
            decision: Approval.decision(.denied, at: harness)
        ))
            != nil
        async let third: Bool = await (try? harness.coordinator.cancelWaiting(id)) != nil
        // One answer resumes; a cancel that lands after it cancels the resumed run instead of being refused.
        let resumes = await [first, second].count { $0 }
        let cancelled = await third
        #expect(resumes + (cancelled ? 1 : 0) >= 1)
        #expect(resumes <= 1)
        _ = await harness.coordinator.completion(of: id)
        let slugs = await harness.executions(id).map(\.actionSlug.rawValue)
        #expect(slugs.count { $0 == "yes" || $0 == "no" } <= 1)
        #expect(slugs.count { $0 == "sibling" } <= 1)
        #expect(slugs.count { $0 == "ask" } == 1)
    }

    @Test("An answer that arrives before the pause is recorded waits for it, then resumes")
    func answerBeforePause() async throws {
        let harness = Approval.harness()
        let flow = Approval.branching()
        await harness.flows.add(flow)
        let id = try await harness.start(flow)
        try await harness.coordinator.resume(runID: id, decision: Approval.decision(.approved, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.executions(id).map(\.actionSlug) == ["start", "ask", "yes", "sibling"])
    }

    @Test("A resumed run takes a limiter slot again and waits for one when none is free")
    func resumeTakesSlot() async throws {
        let gate = Gate()
        let probe = Probe()
        let harness = RunnerHarness(maxConcurrentRuns: 1) {
            $0.register(SuspendingExecutor(), for: .approval)
            $0.register(BlockingExecutor(gate: gate, probe: probe), for: .notify)
        }
        let id = try await Approval.startAndPause(harness, Approval.branching())
        #expect(await eventually { await harness.coordinator.runningCount == 0 })
        let blocker = Build.chain("blocker", [Build.action("hold", .notify)])
        await harness.flows.add(blocker)
        let blockerID = try await harness.start(blocker)
        await probe.waitFor(count: 1)
        try await harness.coordinator.resume(runID: id, decision: Approval.decision(.approved, at: harness))
        #expect(await eventually { await harness.coordinator.waitingForSlotCount == 1 })
        #expect(await harness.executions(id, "yes").isEmpty)
        await gate.open("blocker")
        #expect(await harness.coordinator.completion(of: blockerID)?.run.status == .succeeded)
        #expect(await harness.coordinator.completion(of: id)?.run.status == .succeeded)
        #expect(await eventually { await harness.coordinator.runningCount == 0 })
    }

    @Test("An Approval reached after a retried step and an on_error continue failure resumes the rest in order")
    func retriesAndContinue() async throws {
        let harness = RunnerHarness {
            $0.register(SuspendingExecutor(), for: .approval)
            $0.register(FlakyExecutor(failures: 1), for: .deviceAction)
            $0.register(ThrowingExecutor(error: ActionError(code: "nope", message: "no")), for: .notify)
        }
        // start → flaky (retry 1) → bad (continue) → [error] ask, [default] after_bad; flaky → tail
        let flow = Flow(
            slug: "retry",
            name: "Retry",
            actions: [
                Build.trigger(),
                Build.action("flaky", .deviceAction, ["on_error": "retry", "retry": ["count": 1, "backoff": "fixed"]]),
                Build.action("bad", .notify, ["on_error": "continue"]),
                Approval.ask(),
                Build.transform("yes", ["code": "{{ bad.error.code }}", "v": "{{ flaky.confirmed_value }}"]),
                Build.transform("after_bad", ["code": "{{ bad.error.code }}"]),
                Build.transform("tail", ["ok": true]),
            ],
            edges: [
                Edge(from: "start", to: "flaky"),
                Edge(from: "flaky", to: "bad"),
                Edge(from: "bad", port: .error, to: "ask"),
                Edge(from: "bad", to: "after_bad"),
                Edge(from: "ask", port: .approved, to: "yes"),
                Edge(from: "flaky", to: "tail"),
            ]
        )
        await harness.flows.add(flow)
        let id = try await harness.start(flow)
        await waitForSleeper(on: harness.clock, deadline: harness.at(1))
        await harness.clock.advance(by: 1)
        #expect(await eventually { await harness.store.run(id)?.status == .waiting })
        try await harness.coordinator.resume(runID: id, decision: Approval.decision(.approved, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.executions(id).map(\.actionSlug) == [
            "start", "flaky", "flaky", "bad", "ask", "yes", "after_bad", "tail",
        ])
        #expect(await harness.output(id, "yes") == ["code": "nope", "v": 60])
        #expect(await harness.output(id, "after_bad") == ["code": "nope"])
    }

    @Test("A second wait that times out on a running child is a timeout, not the earlier paused child's flow_failed")
    func stalePausedChild() async throws {
        let gate = Gate()
        let probe = Probe()
        let harness = RunnerHarness {
            $0.register(SuspendingExecutor(), for: .approval)
            $0.register(BlockingExecutor(gate: gate, probe: probe), for: .notify)
        }
        await harness.flows.add(Build.chain("asks", [Approval.ask()]))
        await harness.flows.add(Build.chain("slow", [Build.action("hang", .notify)]))
        var first = Build.sendToFlow("first", target: "asks", timeout: 5)
        first.config["on_error"] = "continue"
        let parent = Build.chain("caller", [first, Build.sendToFlow("second", target: "slow", timeout: 5)])
        let id = try await harness.start(parent)
        // `first` times out only once its child has paused at the Approval, so the timeout is explained.
        let firstPaused = await waitUntil("the first child to pause at its Approval") {
            guard let execution = await harness.executions(id, "first").first?.id else { return false }
            return await harness.coordinator.pausedChild(of: id, execution: execution) != nil
        }
        try #require(firstPaused)
        // Any other execution (a later step whose timeout fires before it has started its own child) sees none.
        #expect(await harness.coordinator.pausedChild(of: id, execution: ExecutionID()) == nil)
        await waitForSleeper(on: harness.clock, deadline: harness.at(5))
        await harness.clock.advance(by: 5)
        // `second` times out while its own child is running and the first child is still paused.
        await waitForSleeper(on: harness.clock, deadline: harness.at(10))
        try #require(await probe.waitFor(count: 1))
        await harness.clock.advance(by: 5)
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(await harness.executions(id, "first").first?.error?.code == "flow_failed")
        #expect(await harness.executions(id, "second").first?.error?.code == "timeout")
        #expect(outcome.run.error?.code == "timeout")
    }

    @Test("A stored tree that no longer fits its snapshot fails resume_failed and closes the waiting execution")
    func treeMismatch() async throws {
        let harness = Approval.harness()
        let flow = Build.chain("mismatch", [Build.transform("pre", ["n": 1]), Approval.ask()])
        let id = try await Approval.startAndPause(harness, flow)
        // The same version without `pre`: the paused action is still there, its path is not.
        var broken = flow
        broken.actions.removeAll { $0.slug == "pre" }
        broken.edges = [Edge(from: "start", to: "ask")]
        await harness.flows.add(broken)
        try await harness.coordinator.resume(runID: id, decision: Approval.decision(.approved, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .failed)
        #expect(outcome.run.error?.code == "resume_failed")
        let ask = try #require(await harness.executions(id, "ask").first)
        #expect(ask.status != .waiting)
        #expect(ask.finishedAt != nil)
    }

    @Test(
        "cancelWaiting on a resumed run still queued drops the job: aborted with the reason, the step cancelled",
        arguments: WaitingRunCancellation.allCases
    )
    func cancelQueuedResume(_ reason: WaitingRunCancellation) async throws {
        let gate = Gate()
        let probe = Probe()
        let harness = RunnerHarness(maxConcurrentRuns: 1) {
            $0.register(SuspendingExecutor(), for: .approval)
            $0.register(BlockingExecutor(gate: gate, probe: probe), for: .notify)
        }
        let id = try await Approval.startAndPause(harness, Approval.branching())
        let blocker = Build.chain("blocker", [Build.action("hold", .notify)])
        await harness.flows.add(blocker)
        let blockerID = try await harness.start(blocker)
        await probe.waitFor(count: 1)
        try await harness.coordinator.resume(runID: id, decision: Approval.decision(.approved, at: harness))
        #expect(await eventually { await harness.coordinator.waitingForSlotCount == 1 })
        let outcome = try await harness.coordinator.cancelWaiting(id, reason: reason)
        #expect(outcome.run.status == .aborted)
        #expect(outcome.run.error?.code == reason.rawValue)
        #expect(await harness.store.run(id)?.status == .aborted)
        let ask = try #require(await harness.executions(id, "ask").first)
        #expect(ask.status == .cancelled && ask.error?.code == reason.rawValue)
        #expect(await harness.executions(id).map(\.actionSlug) == ["start", "ask"])
        await gate.open("blocker")
        #expect(await harness.coordinator.completion(of: blockerID)?.run.status == .succeeded)
        #expect(await eventually { await harness.coordinator.runningCount == 0 })
    }

    @Test("cancelWaiting on a resumed run that has started cancels it like any running run")
    func cancelStartedResume() async throws {
        let gate = Gate()
        let probe = Probe()
        let harness = RunnerHarness {
            $0.register(SuspendingExecutor(), for: .approval)
            $0.register(BlockingExecutor(gate: gate, probe: probe), for: .notify)
        }
        let flow = Flow(
            slug: "slowyes",
            name: "Slow yes",
            actions: [Build.trigger(), Approval.ask(), Build.action("hold", .notify)],
            edges: [Edge(from: "start", to: "ask"), Edge(from: "ask", port: .approved, to: "hold")]
        )
        let id = try await Approval.startAndPause(harness, flow)
        try await harness.coordinator.resume(runID: id, decision: Approval.decision(.approved, at: harness))
        await probe.waitFor(count: 1)
        let outcome = try await harness.coordinator.cancelWaiting(id, reason: .flowDisabled)
        #expect(outcome.run.status == .aborted)
        #expect(outcome.run.error?.code == "cancelled")
        #expect(await harness.executions(id, "ask").first?.status == .succeeded)
        #expect(await harness.executions(id, "hold").first?.status == .cancelled)
    }
}
