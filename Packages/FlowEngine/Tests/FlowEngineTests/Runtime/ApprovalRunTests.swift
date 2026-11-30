// ApprovalRunTests — waiting runs, resume by completing the tree, cancel codes (ADR 0040 §3, test plan).

@testable import FlowEngine
import Foundation
import Testing

/// Approval stand-in: posts nothing and pauses the run.
struct SuspendingExecutor: ActionExecutor {
    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        .suspended(ApprovalHandle(approvalID: UUID(), expiresAt: RunnerHarness.t0.addingTimeInterval(600)))
    }
}

@Suite("Approval runs (ADR 0040 §3)")
struct ApprovalRunTests {
    typealias Build = FlowBuilder

    static func harness(maxConcurrentRuns: Int = 8) -> RunnerHarness {
        RunnerHarness(maxConcurrentRuns: maxConcurrentRuns) { $0.register(SuspendingExecutor(), for: .approval) }
    }

    static func ask(_ slug: Slug = "ask", onTimeout: String? = nil) -> Action {
        var config: [String: JSONValue] = ["title": "Was that you?"]
        if let onTimeout {
            config["on_timeout"] = .string(onTimeout)
        }
        return Build.action(slug, .approval, config)
    }

    /// `start → ask`, `ask.approved → yes`, `ask.denied → no`, plus `start → sibling` after `ask`.
    static func branching(onTimeout: String? = nil) -> Flow {
        Flow(
            slug: "guarded",
            name: "Guarded",
            actions: [
                Build.trigger(), ask(onTimeout: onTimeout),
                Build.transform("yes", ["said": "{{ ask.decision }}", "value": "{{ trigger.value }}"]),
                Build.transform("no", ["said": "{{ ask.decision }}"]),
                Build.transform("sibling", ["seen": "{{ trigger.value }}"]),
            ],
            edges: [
                Edge(from: "start", to: "ask"),
                Edge(from: "ask", port: .approved, to: "yes"),
                Edge(from: "ask", port: .denied, to: "no"),
                Edge(from: "start", to: "sibling"),
            ]
        )
    }

    static func decision(_ outcome: ApprovalDecision.Outcome, at harness: RunnerHarness) -> ApprovalDecision {
        ApprovalDecision(
            outcome: outcome,
            decidedBy: .mac,
            decidedAt: harness.at(42),
            waitedMilliseconds: 42000,
            channel: "mac"
        )
    }

    @discardableResult
    static func startAndPause(_ harness: RunnerHarness, _ flow: Flow) async throws -> RunID {
        await harness.flows.add(flow)
        let id = try await harness.start(flow)
        let paused = await eventually { await harness.store.run(id)?.status == .waiting }
        #expect(paused, "the run pauses waiting")
        return id
    }

    @Test("Suspending records the execution and the run waiting, releases the slot and starts nothing more")
    func suspend() async throws {
        let harness = Self.harness(maxConcurrentRuns: 1)
        let id = try await Self.startAndPause(harness, Self.branching())
        let ask = try #require(await harness.executions(id, "ask").first)
        #expect(ask.status == .waiting)
        #expect(ask.finishedAt == nil && ask.output == nil)
        #expect(ask.input == ["value": 75])
        let run = try #require(await harness.store.run(id))
        #expect(run.finishedAt == nil && run.error == nil)
        #expect(await harness.executions(id).map(\.actionSlug) == ["start", "ask"])
        #expect(await eventually { await harness.coordinator.runningCount == 0 })
        #expect(await harness.coordinator.outcome(of: id) == nil)

        // The only slot is free: another run executes while this one waits.
        let other = Build.chain("other", [Build.transform("t", ["ok": true])])
        let outcome = try await harness.run(other)
        #expect(outcome.run.status == .succeeded)
    }

    @Test("Approved routes the approved edges only, then the unstarted sibling, with the decision in context")
    func approved() async throws {
        let harness = Self.harness()
        let id = try await Self.startAndPause(harness, Self.branching())
        await harness.clock.advance(by: 42)
        try await harness.coordinator.resume(runID: id, decision: Self.decision(.approved, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(outcome.run.startedAt == RunnerHarness.t0)
        #expect(await harness.executions(id).map(\.actionSlug) == ["start", "ask", "yes", "sibling"])
        let ask = try #require(await harness.executions(id, "ask").first)
        #expect(ask.status == .succeeded)
        #expect(ask.output?["decision"] == "approved")
        #expect(ask.output?["decided_by"] == ["channel": "mac", "id": .null, "name": "This Mac"])
        #expect(await harness.output(id, "yes") == ["said": "approved", "value": 75])
        #expect(await harness.output(id, "sibling") == ["seen": 75])
        let yes = try #require(await harness.executions(id, "yes").first)
        #expect(yes.parentExecutionID == ask.id && yes.port == .approved)
        #expect(yes.startedAt == harness.at(42))
        #expect(await harness.store.runs.count == 1)
    }

    @Test("Denied, and timed_out with on_timeout both ways, take the matching port", arguments: [
        (ApprovalDecision.Outcome.denied, nil as String?, "no"),
        (.timedOut, nil, "no"),
        (.timedOut, "denied", "no"),
        (.timedOut, "approved", "yes"),
    ])
    func ports(_ outcome: ApprovalDecision.Outcome, onTimeout: String?, expected: String) async throws {
        let harness = Self.harness()
        let id = try await Self.startAndPause(harness, Self.branching(onTimeout: onTimeout))
        try await harness.coordinator.resume(runID: id, decision: Self.decision(outcome, at: harness))
        let finished = try #require(await harness.coordinator.completion(of: id))
        #expect(finished.run.status == .succeeded)
        #expect(await harness.executions(id).map(\.actionSlug.rawValue) == ["start", "ask", expected, "sibling"])
        #expect(await harness.output(id, Slug(rawValue: expected) ?? "x")?["said"] == .string(outcome.rawValue))
        if outcome == .timedOut {
            #expect(await harness.executions(id, "ask").first?.output?["decided_by"] == .null)
        }
    }

    @Test("Completing the tree: unstarted branches at every level run in edge order; nothing succeeded re-runs")
    func completeTheTree() async throws {
        let harness = Self.harness()
        // start → pre → (disabled) pass → ask → yes;  pass → after_pass;  pre → after_pre;  start → sibling
        let flow = Flow(
            slug: "nested",
            name: "Nested",
            actions: [
                Build.trigger(),
                Build.transform("pre", ["n": 1]),
                Build.transform("pass", ["never": true], enabled: false),
                Self.ask(),
                Build.transform("yes", ["pre": "{{ pre.n }}", "said": "{{ ask.decision }}"]),
                Build.transform("after_pass", ["pass": "{{ pass }}", "pre": "{{ pre.n }}"]),
                Build.transform("after_pre", ["ok": true]),
                Build.transform("sibling", ["ok": true]),
                Build.transform("done_before", ["ok": true]),
            ],
            edges: [
                Edge(from: "start", to: "done_before"),
                Edge(from: "start", to: "pre"),
                Edge(from: "pre", to: "pass"),
                Edge(from: "pass", to: "ask"),
                Edge(from: "ask", port: .approved, to: "yes"),
                Edge(from: "pass", to: "after_pass"),
                Edge(from: "pre", to: "after_pre"),
                Edge(from: "start", to: "sibling"),
            ]
        )
        let id = try await Self.startAndPause(harness, flow)
        #expect(await harness.executions(id).map(\.actionSlug) == ["start", "done_before", "pre", "ask"])
        try await harness.coordinator.resume(runID: id, decision: Self.decision(.approved, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.executions(id).map(\.actionSlug) == [
            "start", "done_before", "pre", "ask", "yes", "after_pass", "after_pre", "sibling",
        ])
        #expect(await harness.output(id, "yes") == ["pre": 1, "said": "approved"])
        #expect(await harness.output(id, "after_pass") == ["pass": .null, "pre": 1])
        let pre = try #require(await harness.executions(id, "pre").first)
        #expect(await harness.executions(id, "after_pass").first?.parentExecutionID == pre.id)
        #expect(outcome.returnValue == ["ok": true])
    }

    @Test("A second Approval pauses the resumed run again; the second resume completes it")
    func twoApprovals() async throws {
        let harness = Self.harness()
        let flow = Build.chain("twice", [Self.ask("first"), Self.ask("second")])
        var edges = flow.edges
        edges = edges.map { $0.from == "first" ? Edge(from: "first", port: .approved, to: "second") : $0 }
        let twice = Flow(slug: flow.slug, name: flow.name, actions: flow.actions + [
            Build.transform("end", ["a": "{{ first.decision }}", "b": "{{ second.decision }}"]),
        ], edges: edges + [Edge(from: "second", port: .denied, to: "end")])
        let id = try await Self.startAndPause(harness, twice)
        try await harness.coordinator.resume(runID: id, decision: Self.decision(.approved, at: harness))
        #expect(await eventually { await harness.executions(id, "second").first?.status == .waiting })
        #expect(await eventually { await harness.store.run(id)?.status == .waiting })
        try await harness.coordinator.resume(runID: id, decision: Self.decision(.denied, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.output(id, "end") == ["a": "approved", "b": "denied"])
        #expect(await harness.executions(id).map(\.actionSlug) == ["start", "first", "second", "end"])
    }

    @Test("An Approval on the error branch of a stop action resumes, then the run fails with the original error")
    func errorBranchUnderStop() async throws {
        let harness = RunnerHarness {
            $0.register(SuspendingExecutor(), for: .approval)
            $0.register(ThrowingExecutor(error: ActionError(code: "device_unreachable", message: "gone")), for: .notify)
        }
        let flow = Flow(
            slug: "fails",
            name: "Fails",
            actions: [
                Build.trigger(),
                Build.action("bad", .notify),
                Self.ask(),
                Build.transform("yes", ["code": "{{ bad.error.code }}"]),
            ],
            edges: [
                Edge(from: "start", to: "bad"),
                Edge(from: "bad", port: .error, to: "ask"),
                Edge(from: "ask", port: .approved, to: "yes"),
            ]
        )
        let id = try await Self.startAndPause(harness, flow)
        try await harness.coordinator.resume(runID: id, decision: Self.decision(.approved, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .failed)
        #expect(outcome.run.error?.code == "device_unreachable")
        #expect(await harness.output(id, "yes") == ["code": "device_unreachable"])
    }

    @Test(
        "Cancel, disable and delete end a waiting run aborted with their codes",
        arguments: WaitingRunCancellation.allCases
    )
    func cancelWaiting(_ reason: WaitingRunCancellation) async throws {
        let harness = Self.harness()
        let id = try await Self.startAndPause(harness, Self.branching())
        async let waited = harness.coordinator.completion(of: id)
        await harness.clock.advance(by: 5)
        let outcome = try await harness.coordinator.cancelWaiting(id, reason: reason)
        #expect(outcome.run.status == .aborted)
        #expect(outcome.run.error?.code == reason.rawValue)
        #expect(outcome.run.finishedAt == harness.at(5))
        #expect(await waited == outcome)
        #expect(await harness.store.run(id)?.status == .aborted)
        let ask = try #require(await harness.executions(id, "ask").first)
        #expect(ask.status == .cancelled && ask.error?.code == reason.rawValue)
        #expect(await harness.executions(id).count == 2)
        await #expect(throws: ActionError.self) {
            try await harness.coordinator.resume(runID: id, decision: Self.decision(.approved, at: harness))
        }
    }

    @Test("cancel(_:) and cancelAll() leave a waiting run alone")
    func cancelAllKeepsWaiting() async throws {
        let harness = Self.harness()
        let id = try await Self.startAndPause(harness, Self.branching())
        await harness.coordinator.cancel(id)
        await harness.coordinator.cancelAll()
        #expect(await harness.store.run(id)?.status == .waiting)
        try await harness.coordinator.resume(runID: id, decision: Self.decision(.approved, at: harness))
        #expect(await harness.coordinator.completion(of: id)?.run.status == .succeeded)
    }

    @Test("A run that is not waiting cannot be resumed or cancelled through the waiting path")
    func notWaiting() async throws {
        let harness = Self.harness()
        let done = try await harness.run(Build.chain("plain", [Build.transform("t", ["ok": true])]))
        do {
            try await harness.coordinator.resume(runID: done.run.id, decision: Self.decision(.approved, at: harness))
            Issue.record("expected run_not_waiting")
        } catch let error as ActionError {
            #expect(error.code == "run_not_waiting")
        }
        await #expect(throws: ActionError.self) { try await harness.coordinator.cancelWaiting(RunID()) }
        let id = try await Self.startAndPause(harness, Self.branching())
        try await harness.coordinator.resume(runID: id, decision: Self.decision(.approved, at: harness))
        await #expect(throws: ActionError.self) {
            try await harness.coordinator.resume(runID: id, decision: Self.decision(.denied, at: harness))
        }
        #expect(await harness.coordinator.completion(of: id)?.run.status == .succeeded)
        #expect(await harness.executions(id, "no").isEmpty)
    }

    @Test("After a relaunch a second coordinator resumes from the store against the Flow version the run began")
    func relaunch() async throws {
        let harness = Self.harness()
        let original = Self.branching()
        let id = try await Self.startAndPause(harness, original)
        var edited = original
        edited.version = 2
        edited.actions = edited.actions.map { action in
            guard action.slug == "yes" else { return action }
            var changed = action
            changed.config["template"] = ["edited": true]
            return changed
        }
        await harness.flows.add(edited)

        var executors = ActionExecutors.pure(clock: harness.clock)
        executors.register(SuspendingExecutor(), for: .approval)
        let relaunched = RunCoordinator(
            flows: harness.flows,
            executors: executors,
            store: harness.store,
            environment: FakeEnvironment(),
            clock: harness.clock
        )
        #expect(await relaunched.completion(of: id) == nil)
        try await relaunched.resume(runID: id, decision: Self.decision(.approved, at: harness))
        let outcome = try #require(await relaunched.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(outcome.run.flowVersion == 1)
        #expect(await harness.output(id, "yes") == ["said": "approved", "value": 75])
    }

    @Test("A resume whose Flow is gone ends the run aborted with flow_deleted")
    func flowGone() async throws {
        let harness = Self.harness()
        let flow = Self.branching()
        let id = try await Self.startAndPause(harness, flow)
        await harness.flows.remove(id: flow.id)
        try await harness.coordinator.resume(runID: id, decision: Self.decision(.approved, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .aborted)
        #expect(outcome.run.error?.code == "flow_deleted")
        #expect(await harness.executions(id, "ask").first?.status == .cancelled)
    }

    @Test("A child's Approval under a parent wait fails the parent with flow_failed at its timeout; the child waits")
    func approvalInWaitedFlow() async throws {
        let harness = Self.harness()
        let child = Build.chain("child", [Self.ask()], returnAction: "ask")
        await harness.flows.add(child)
        let parent = Build.chain("caller", [Build.sendToFlow("call", target: "child", timeout: 5)])
        let id = try await harness.start(parent)
        #expect(await eventually { await harness.store.runs.contains { $0.status == .waiting } })
        let childRun = try #require(await harness.store.runs.first { $0.flowID == child.id })
        await waitForSleeper(on: harness.clock, deadline: harness.at(5))
        await harness.clock.advance(by: 5)
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .failed)
        #expect(outcome.run.error?.code == "flow_failed")
        #expect(await harness.executions(id, "call").first?.error?.code == "flow_failed")
        #expect(await harness.store.run(childRun.id)?.status == .waiting)
        #expect(await harness.coordinator.runningCount == 0)

        try await harness.coordinator.resume(runID: childRun.id, decision: Self.decision(.approved, at: harness))
        let finished = try #require(await harness.coordinator.completion(of: childRun.id))
        #expect(finished.run.status == .succeeded)
        #expect(finished.returnValue?["decision"] == "approved")
    }

    @Test("A child answered within the parent's timeout returns its value to the waiting parent")
    func answeredInTime() async throws {
        let harness = Self.harness()
        let child = Build.chain("child", [Self.ask()], returnAction: "ask")
        await harness.flows.add(child)
        let id = try await harness.start(Build.chain(
            "caller",
            [Build.sendToFlow("call", target: "child", timeout: 30)]
        ))
        #expect(await eventually { await harness.store.runs.contains { $0.status == .waiting } })
        let childRun = try #require(await harness.store.runs.first { $0.flowID == child.id })
        try await harness.coordinator.resume(runID: childRun.id, decision: Self.decision(.denied, at: harness))
        let outcome = try #require(await harness.coordinator.completion(of: id))
        #expect(outcome.run.status == .succeeded)
        #expect(await harness.output(id, "call")?["decision"] == "denied")
    }

    @Test("Only an Approval may pause a run; another executor that tries fails with executor_failed")
    func onlyApprovalSuspends() async throws {
        let harness = RunnerHarness { $0.register(SuspendingExecutor(), for: .notify) }
        let outcome = try await harness.run(Build.chain("sneaky", [Build.action("note", .notify)]))
        #expect(outcome.run.status == .failed)
        #expect(outcome.run.error?.code == "executor_failed")
    }

    @Test("Executors see their own execution id")
    func executionID() async throws {
        let probe = Probe()
        struct IDExecutor: ActionExecutor {
            let probe: Probe
            func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
                await probe.record(input.executionID.description)
                return ExecutionResult(output: .null)
            }
        }
        let harness = RunnerHarness { $0.register(IDExecutor(probe: probe), for: .notify) }
        let outcome = try await harness.run(Build.chain("ids", [Build.action("note", .notify)]))
        let recorded = await probe.events
        #expect(await recorded == [harness.executions(outcome.run.id, "note").first?.id.description ?? "-"])
    }
}
