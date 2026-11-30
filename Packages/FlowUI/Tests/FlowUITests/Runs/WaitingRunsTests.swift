// WaitingRunsTests — waiting runs in the drawer and the Flow gestures that touch them (D-145): the waiting row's line,
// the Cancel run… confirm, the Steps pane's time left, D-22 picking the waiting step, the "Turn off …?" confirm
// before disabling a Flow with waiting runs and the Delete Flow line. In-memory runtime, invented data only.

import FlowEngine
@testable import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Waiting runs (D-145)")
@MainActor
struct WaitingRunsTests {
    static let flow = Flow(
        slug: "guard", name: "Porch light guard",
        actions: [
            Action(slug: "start", type: .schedule, name: "Start", position: Point(x: 0, y: 0)),
            Action(
                slug: "ask",
                type: .approval,
                name: "Was that you?",
                config: ["title": "Was that you?"],
                position: Point(x: 0, y: 140)
            ),
        ],
        edges: [Edge(from: "start", to: "ask")]
    )

    @MainActor
    struct Harness {
        let runtime: AppRuntime
        let app: AppModel
        let runs: RunsModel
        let flow: Flow

        func stop() async {
            runs.stop()
            await app.stop()
            await runtime.stop()
        }
    }

    func harness() async throws -> Harness {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        var flow = Self.flow
        flow.enabled = true
        let saved = try await repository.save(flow, at: UITest.t0)
        let app = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        app.start()
        await app.waitUntilLoaded()
        app.open(saved.id)
        let runs = RunsModel(app: app, calendar: .fixed(), tickInterval: .seconds(3600), now: { UITest.t0 })
        return Harness(runtime: runtime, app: app, runs: runs, flow: saved)
    }

    /// Records a run paused at the Approval.
    func recordWaiting(_ h: Harness) async throws -> (run: Run, waiting: ExecutionID) {
        var builder = RunBuilder(flow: h.flow, status: .waiting, startedAt: UITest.t0.addingTimeInterval(-120))
        builder.run.finishedAt = nil
        let root = builder.add("start")
        let waiting = builder.add("ask", after: root, status: .waiting, output: .null)
        let repository = try #require(await h.runtime.runRepository)
        try await repository.recordRunStarted(builder.run)
        for execution in builder.executions {
            try await repository.recordExecutionFinished(execution)
        }
        try await repository.recordRunFinished(builder.run)
        return (builder.run, waiting)
    }

    static func summary(run: RunID, execution: ExecutionID) -> ApprovalSummary {
        ApprovalSummary(
            approvalID: UUID(), runID: run, executionID: execution, channelID: UUID(), channelName: "This Mac",
            state: .pending, requestedAt: UITest.t0.addingTimeInterval(-120),
            expiresAt: UITest.t0.addingTimeInterval(480), onTimeout: .denied, title: "Was that you?", decision: nil,
            decidedBy: nil, decidedAt: nil
        )
    }

    @Test("A waiting row reads Waiting for <channel> · time left; its step shows time left and is selected")
    func waitingRow() async throws {
        let h = try await harness()
        let (run, waiting) = try await recordWaiting(h)
        #expect(await h.app.waitingRunCount(for: h.flow.id) == 1)
        h.runs.start()
        await h.runs.settle()
        let row = try #require(h.runs.rows.first)
        #expect(row.run.status == .waiting)
        #expect(h.runs.approvalLine(for: row) == "Waiting for an answer")
        h.runs.setApproval(Self.summary(run: run.id, execution: waiting), for: run.id)
        #expect(h.runs.approvalLine(for: row) == "Waiting for This Mac · 8 min left")
        h.runs.select(run.id)
        await h.runs.settle()
        // The in-memory runtime asked no real question, so its summary is set by hand after the reads settle.
        h.runs.setApproval(Self.summary(run: run.id, execution: waiting), for: run.id)
        #expect(h.runs.selectedStepID == waiting)
        let step = try #require(h.runs.selectedStep)
        #expect(h.runs.timeLeft(for: step) == "8 min left")
        #expect(h.runs.approvalOutputLine(for: step)?.hasPrefix("No answer yet. Asked on This Mac at") == true)
        #expect(h.app.runOverlay?.nodes["ask"]?.note == "Waiting for This Mac · 8 min left")
        await h.stop()
    }

    @MainActor
    final class TestClock {
        var date = UITest.t0
    }

    @Test("Time left follows the deadline, not the wall-clock minute: 7 min left, then Timing out… on time")
    func timeLeftTicksWithTheDeadline() async throws {
        let h = try await harness()
        let (run, waiting) = try await recordWaiting(h)
        let clock = TestClock()
        let runs = RunsModel(
            app: h.app, calendar: .fixed(), tickInterval: .seconds(3600), now: { clock.date }
        )
        runs.start()
        await runs.settle()
        var summary = Self.summary(run: run.id, execution: waiting)
        summary.expiresAt = UITest.t0.addingTimeInterval(8 * 60 + 30)
        runs.setApproval(summary, for: run.id)
        let row = try #require(runs.rows.first)
        #expect(runs.approvalLine(for: row) == "Waiting for This Mac · 8 min left")
        // 31 s later, still inside the same wall-clock minute: 7 min 59 s are left.
        clock.date = UITest.t0.addingTimeInterval(31)
        runs.tick()
        #expect(runs.approvalLine(for: row) == "Waiting for This Mac · 7 min left")
        // Past the deadline, again inside one wall-clock minute.
        summary.expiresAt = UITest.t0.addingTimeInterval(40)
        runs.setApproval(summary, for: run.id)
        clock.date = UITest.t0.addingTimeInterval(45)
        runs.tick()
        #expect(runs.approvalLine(for: row) == "Waiting for This Mac · Timing out…")
        runs.stop()
        await h.stop()
    }

    @Test("Cancel run… asks first; Keep waiting changes nothing; only a waiting run offers it")
    func cancelConfirm() async throws {
        let h = try await harness()
        let (run, waiting) = try await recordWaiting(h)
        h.runs.start()
        await h.runs.settle()
        h.runs.setApproval(Self.summary(run: run.id, execution: waiting), for: run.id)
        #expect(h.runs.canCancel(run.id))
        h.runs.requestCancel(run.id)
        await h.runs.settle()
        h.runs.setApproval(Self.summary(run: run.id, execution: waiting), for: run.id)
        #expect(h.runs.pendingCancel == run.id)
        #expect(h.runs.cancelMessage == "The question in This Mac is withdrawn and “Porch light guard” stops at "
            + "“Was that you?”. Nothing after it runs.")
        h.runs.dismissCancel()
        #expect(h.runs.pendingCancel == nil)
        #expect(h.runs.rows.first?.run.status == .waiting)
        #expect(!h.runs.canCancel(RunID()))
        await h.stop()
    }

    @Test("Turning off a Flow with waiting runs asks first; Cancel leaves it on, Turn off turns it off")
    func disableConfirm() async throws {
        let h = try await harness()
        _ = try await recordWaiting(h)
        await h.app.setEnabled(false, for: h.flow.id)
        let pending = try #require(h.app.pendingDisable)
        #expect(pending.title == "Turn off “Porch light guard”?")
        #expect(pending.message == "Its open question is withdrawn and that run stops.")
        #expect(h.app.flow(h.flow.id)?.enabled == true)
        h.app.cancelDisable()
        #expect(h.app.pendingDisable == nil && h.app.flow(h.flow.id)?.enabled == true)
        await h.app.setEnabled(false, for: h.flow.id)
        await h.app.confirmDisable()
        #expect(h.app.pendingDisable == nil && h.app.flow(h.flow.id)?.enabled == false)
        await h.stop()
    }

    @Test("Deleting goes through the runtime and the confirm names the open questions")
    func deleteFlow() async throws {
        let h = try await harness()
        _ = try await recordWaiting(h)
        #expect(SidebarView.deleteMessage(waiting: 2)
            ==
            "Its versions and run history are deleted too. This cannot be undone. Its 2 open questions are withdrawn.")
        #expect(SidebarView.deleteMessage(waiting: 0)
            == "Its versions and run history are deleted too. This cannot be undone.")
        #expect(WaitingRunsText.disableMessage(2) == "Its 2 open questions are withdrawn and those runs stop.")
        await h.app.deleteFlow(h.flow.id)
        #expect(h.app.flows.isEmpty)
        #expect(try await h.runtime.flowRepository?.flow(id: h.flow.id) == nil)
        await h.stop()
    }

    @Test("A public URL change re-reads the channels and bumps the revision the inspector's readiness keys on")
    func approvalsRevisionFollowsChanges() async throws {
        let h = try await harness()
        try await UITest.waitUntil("channels read") { h.app.approvalChannels != nil }
        let before = h.app.approvalsRevision
        // The records do not change, but a channel's readiness ("Needs a public URL") does.
        _ = try await h.runtime.setApprovalsPublicURL("https://mac.example.ts.net")
        try await UITest.waitUntil("revision bumped") { h.app.approvalsRevision > before }
        await h.stop()
    }

    @Test("The waiting glyph, chip and step order")
    func glyphAndChips() {
        #expect(RunStatus.chipOrder.map(\.chipTitle) == ["Success", "Error", "Running", "Waiting", "Aborted"])
        var builder = RunBuilder(flow: Self.flow, status: .waiting)
        let root = builder.add("start")
        let waiting = builder.add("ask", after: root, status: .waiting)
        #expect(RunSteps.mostRelevant(builder.executions)?.id == waiting)
        #expect(RunSteps.mostRelevant(builder.executions)?.tab == .output)
    }
}
