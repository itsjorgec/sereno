// ApprovalLaunchAnswerTests — a Mac notification answered while Sereno was not running (ADR 0040 §4(a), D-148): the
// click that launches the app is queued until the store is open and applied before the launch re-post; a question
// still on screen keeps its token at launch and on wake; a plain click finds the run to show. Invented data only.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Approvals: answers that launch Sereno (ADR 0040 §4(a))", .timeLimit(.minutes(1)))
struct ApprovalLaunchAnswerTests {
    private struct Asked {
        let harness: ApprovalHarness
        let flow: Flow
        let runID: RunID
        let approvalID: UUID
        let token: String
    }

    /// A first runtime that asked one Mac question (still running; the test stops it).
    private func asked() async throws -> Asked {
        let first = ApprovalHarness()
        await first.start()
        let flow = try await first.save(ApprovalHarness.flow(timeout: "1h"))
        let id = try await first.run(flow)
        try await first.wait(for: id, .waiting)
        let approval = try #require(try await first.approvals(of: id).first)
        let token = try await first.macToken(of: id)
        return Asked(harness: first, flow: flow, runID: id, approvalID: approval.id, token: token)
    }

    @Test("Approve clicked while Sereno was not running is applied at launch, before the re-post, once")
    func answerBeforeStart() async throws {
        let asked = try await asked()
        let (first, id, token) = (asked.harness, asked.runID, asked.token)
        // The click that launched the app: the notification is gone from Notification Center (nothing showing).
        await first.mac.setShowing([])
        await first.runtime.stop()

        let second = first.relaunched()
        let runtime = second.runtime
        let answer = Task { await runtime.answerApproval(fromNotification: MacApprovalAnswer(
            token: token, decision: .approved
        )) }
        try await poll("answer queued") { await runtime.macAnswers.answers.count == 1 }
        await second.start()
        let result = await answer.value
        guard case .accepted = result else {
            Issue.record("expected accepted, got \(result)")
            return
        }
        try await second.wait(for: id, .succeeded)
        #expect(try await second.succeededSlugs(id).contains("yes"))
        let row = try #require(try await second.approvals(of: id).first)
        #expect(row.state == .answered)
        #expect(row.decidedBy == .mac)
        // Answered before the reconcile: never re-posted, and the notification was withdrawn once.
        #expect(await second.mac.posted.count == 1)
        #expect(await second.mac.updates.count == 1)
        #expect(second.lines.all.contains("approvals: answer queued until start"))
        #expect(!second.lines.all.joined().contains(token))
        // The same token again (a second click) is closed, not accepted twice.
        let again = await runtime.answerApproval(fromNotification: MacApprovalAnswer(token: token, decision: .denied))
        guard case let .closed(closed) = again else {
            Issue.record("expected closed, got \(again)")
            return
        }
        #expect(closed?.decision == .approved)
        await runtime.stop()
    }

    @Test("a question still on screen keeps its notification and token at launch and on wake")
    func showingQuestionKeepsToken() async throws {
        let asked = try await asked()
        let (first, id, token) = (asked.harness, asked.runID, asked.token)
        let approvalID = asked.approvalID
        await first.mac.setShowing([approvalID])
        await first.runtime.stop()

        let second = first.relaunched()
        await second.start()
        await second.runtime.wake()
        #expect(await second.mac.posted.count == 1)
        let row = try #require(try await second.approvals(of: id).first)
        #expect(row.tokenHash == ApprovalToken.hash(token))
        // Re-armed all the same.
        #expect(await second.clock.sleeperDeadlines.contains(ApprovalHarness.t0.addingTimeInterval(3600)))
        let result = await second.runtime.answerApproval(
            fromNotification: MacApprovalAnswer(token: token, decision: .denied)
        )
        guard case .accepted = result else {
            Issue.record("expected accepted, got \(result)")
            return
        }
        try await second.wait(for: id, .succeeded)
        #expect(try await second.succeededSlugs(id).contains("no"))
        await second.runtime.stop()
    }

    @Test("a question dismissed while Sereno runs is re-posted on wake with a fresh token")
    func dismissedQuestionRepostedOnWake() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow(timeout: "1h"))
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let approval = try #require(try await harness.approvals(of: id).first)
        let token = try await harness.macToken(of: id)
        await harness.mac.setShowing([approval.id])
        await harness.runtime.wake()
        #expect(await harness.mac.posted.count == 1)

        await harness.mac.setShowing([])
        await harness.runtime.wake()
        #expect(await harness.mac.posted.count == 2)
        let repost = try #require(await harness.mac.posted.last)
        #expect(repost.isRepost)
        #expect(repost.token != token)
        let stale = await harness.runtime.answerApproval(
            fromNotification: MacApprovalAnswer(token: token, decision: .approved)
        )
        #expect(stale == .closed(nil))
        await harness.runtime.stop()
    }

    @Test("a plain click finds the question's Flow and run, waiting for the store when it launched Sereno")
    func runTarget() async throws {
        let asked = try await asked()
        let (first, flow, id) = (asked.harness, asked.flow, asked.runID)
        let approvalID = asked.approvalID
        await first.runtime.stop()

        let second = first.relaunched()
        let runtime = second.runtime
        let lookup = Task { await runtime.approvalRunTarget(approvalID: approvalID) }
        try await poll("lookup waiting") { await runtime.macAnswers.waiters.count == 1 }
        await second.start()
        #expect(await lookup.value == ApprovalRunTarget(flowID: flow.id, runID: id))
        #expect(await runtime.approvalRunTarget(approvalID: UUID()) == nil)
        await runtime.stop()
    }

    @Test("a runtime that fails to start closes the queued answers and finds no run")
    func failedStartClosesQueue() async throws {
        let harness = ApprovalHarness(databaseURL: URL(filePath: "/dev/null/sereno-approvals/sereno.sqlite"))
        let runtime = harness.runtime
        let answer = Task { await runtime.answerApproval(fromNotification: MacApprovalAnswer(
            token: ApprovalToken.generate(), decision: .approved
        )) }
        let lookup = Task { await runtime.approvalRunTarget(approvalID: UUID()) }
        try await poll("queued") {
            let inbox = await runtime.macAnswers
            return inbox.answers.count == 1 && inbox.waiters.count == 1
        }
        await harness.start()
        guard case .failed = await runtime.status.state else {
            Issue.record("expected the start to fail")
            return
        }
        #expect(await answer.value == .closed(nil))
        #expect(await lookup.value == nil)
        // Later clicks are closed at once rather than queued.
        let later = await runtime.answerApproval(fromNotification: MacApprovalAnswer(
            token: ApprovalToken.generate(), decision: .denied
        ))
        #expect(later == .closed(nil))
    }

    @Test("the approval id comes back from a request identifier; other notifications have none")
    func approvalIDFromIdentifier() {
        let id = UUID()
        let identifier = MacApprovalNotification.requestIdentifier(for: id)
        #expect(MacApprovalNotification.approvalID(fromRequestIdentifier: identifier) == id)
        #expect(MacApprovalNotification.approvalID(fromRequestIdentifier: "sereno.flow.\(id.uuidString)") == nil)
        #expect(MacApprovalNotification.approvalID(fromRequestIdentifier: "sereno.approval.not-an-id") == nil)
        #expect(MacApprovalNotification.approvalID(fromRequestIdentifier: "") == nil)
    }
}
