// ApprovalCoordinatorTests — the approval path through the whole runtime (ADR 0040 test plan): ask on the Mac channel,
// answer once, time out on the manual clock, survive a relaunch, caps, cancel paths, responders, logs.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Approval coordinator (ADR 0040 §3, §4, §8)", .timeLimit(.minutes(1)))
struct ApprovalCoordinatorTests {
    @Test("an Approval pauses the run waiting, posts once, and Approve on the Mac resumes it on approved")
    func approveOnMac() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let status = await harness.runtime.status
        #expect(status.waitingRuns == 1)
        #expect(status.runningRuns == 0)
        #expect(status.approvals.activity.pending == 1)
        let posted = try #require(await harness.mac.posted.first)
        #expect(posted.title == "Was that you?")
        #expect(posted.body == "Porch light just came on.")
        #expect(posted.flowName == "Porch light")
        let row = try #require(try await harness.approvals(of: id).first)
        #expect(row.tokenHash == ApprovalToken.hash(posted.token))
        #expect(row.messageRef == ["recording": 1])

        await harness.clock.advance(by: 48)
        let result = await harness.runtime.answerApproval(
            fromNotification: MacApprovalAnswer(token: posted.token, decision: .approved)
        )
        guard case .accepted = result else {
            Issue.record("expected accepted, got \(result)")
            return
        }
        let run = try await harness.wait(for: id, .succeeded)
        #expect(run.error == nil)
        #expect(try await harness.succeededSlugs(id).contains("yes"))
        #expect(try await !harness.succeededSlugs(id).contains("no"))
        let ask = try #require(try await harness.executions(id).first { $0.actionSlug == "ask" })
        #expect(ask.output?["decision"] == "approved")
        #expect(ask.output?["decided_by"]?["name"] == "This Mac")
        #expect(ask.output?["waited_ms"] == 48000)
        #expect(ask.output?["channel"] == "mac")
        let update = try #require(await harness.mac.updates.first)
        #expect(update.outcome == .approved(by: .mac, at: ApprovalHarness.t0.addingTimeInterval(48)))
        // A second click with the same token changes nothing.
        let again = await harness.runtime.answerApproval(
            fromNotification: MacApprovalAnswer(token: posted.token, decision: .denied)
        )
        guard case let .closed(closed) = again else {
            Issue.record("expected closed, got \(again)")
            return
        }
        #expect(closed?.decision == .approved)
        await harness.runtime.stop()
    }

    @Test("Deny takes the denied port")
    func deny() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let token = try await harness.macToken(of: id)
        _ = await harness.runtime.answerApproval(fromNotification: MacApprovalAnswer(token: token, decision: .denied))
        try await harness.wait(for: id, .succeeded)
        #expect(try await harness.succeededSlugs(id).contains("no"))
        await harness.runtime.stop()
    }

    @Test("no answer times out at expires_at on the manual clock and takes on_timeout's port", arguments: [
        ("denied", "no"), ("approved", "yes"),
    ])
    func timeout(onTimeout: String, slug: String) async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow(timeout: "30s", onTimeout: onTimeout))
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let deadline = ApprovalHarness.t0.addingTimeInterval(30)
        await waitForSleeper(on: harness.clock, deadline: deadline)
        await harness.clock.advance(to: deadline)
        try await harness.wait(for: id, .succeeded)
        #expect(try await harness.succeededSlugs(id).contains(slug))
        let ask = try #require(try await harness.executions(id).first { $0.actionSlug == "ask" })
        #expect(ask.output?["decision"] == "timed_out")
        #expect(ask.output?["decided_by"] == .null)
        #expect(ask.output?["waited_ms"] == 30000)
        let update = try #require(await harness.mac.updates.first)
        #expect(update.outcome == .timedOut(onTimeout: ApprovalConfig.OnTimeout(rawValue: onTimeout) ?? .denied))
        await harness.runtime.stop()
    }

    @Test("a row expired across a relaunch resolves at expires_at in the second runtime")
    func expiredAcrossRelaunch() async throws {
        let first = ApprovalHarness()
        await first.start()
        let flow = try await first.save(ApprovalHarness.flow(timeout: "1m"))
        let id = try await first.run(flow)
        try await first.wait(for: id, .waiting)
        await first.runtime.stop()

        await first.clock.advance(by: 3600)
        let second = first.relaunched()
        await second.start()
        try await second.wait(for: id, .succeeded)
        #expect(try await second.succeededSlugs(id).contains("no"))
        let row = try #require(try await second.approvals(of: id).first)
        #expect(row.state == .timedOut)
        #expect(row.decidedAt == ApprovalHarness.t0.addingTimeInterval(60))
        let ask = try #require(try await second.executions(id).first { $0.actionSlug == "ask" })
        #expect(ask.output?["waited_ms"] == 60000)
        await second.runtime.stop()
    }

    @Test("a pending row survives a relaunch: re-armed, re-posted on the Mac with a fresh token, the old one closed")
    func pendingAcrossRelaunch() async throws {
        let first = ApprovalHarness()
        await first.start()
        let flow = try await first.save(ApprovalHarness.flow(timeout: "1h"))
        let id = try await first.run(flow)
        try await first.wait(for: id, .waiting)
        let oldToken = try await first.macToken(of: id)
        await first.runtime.stop()

        let second = first.relaunched()
        await second.start()
        try await poll("re-post") { await second.mac.posted.count == 2 }
        let repost = try #require(await second.mac.posted.last)
        #expect(repost.isRepost)
        #expect(repost.token != oldToken)
        #expect(await second.clock.sleeperDeadlines.contains(ApprovalHarness.t0.addingTimeInterval(3600)))
        let stale = await second.runtime.answerApproval(
            fromNotification: MacApprovalAnswer(token: oldToken, decision: .approved)
        )
        #expect(stale == .closed(nil))
        _ = await second.runtime.answerApproval(
            fromNotification: MacApprovalAnswer(token: repost.token, decision: .approved)
        )
        try await second.wait(for: id, .succeeded)
        #expect(try await second.succeededSlugs(id).contains("yes"))
        await second.runtime.stop()
    }

    @Test("two concurrent answers: exactly one is accepted")
    func concurrentAnswers() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let token = try await harness.macToken(of: id)
        let runtime = harness.runtime
        async let first = runtime.answerApproval(fromNotification: MacApprovalAnswer(token: token, decision: .approved))
        async let second = runtime.answerApproval(fromNotification: MacApprovalAnswer(token: token, decision: .denied))
        let results = await [first, second]
        let accepted = results.filter {
            if case .accepted = $0 {
                true
            } else {
                false
            }
        }
        #expect(accepted.count == 1)
        try await harness.wait(for: id, .succeeded)
        let slugs = try await harness.succeededSlugs(id)
        #expect(slugs.contains("yes") != slugs.contains("no"))
        await harness.runtime.stop()
    }

    @Test("the 33rd pending question of one Flow fails too_many_pending on the error port")
    func perFlowCap() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        var ids: [RunID] = []
        for _ in 0 ..< Approvals.maxPendingPerFlow {
            let id = try await harness.run(flow)
            try await harness.wait(for: id, .waiting)
            ids.append(id)
        }
        let over = try await harness.run(flow)
        let run = try await harness.wait(for: over, .failed)
        #expect(run.error?.code == Approvals.Code.tooManyPending)
        #expect(await harness.mac.posted.count == Approvals.maxPendingPerFlow)
        #expect(await harness.runtime.status.waitingRuns == Approvals.maxPendingPerFlow)
        await harness.runtime.stop()
    }

    @Test("a channel that cannot post fails the step approval_channel_error and leaves no pending row")
    func channelError() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        await harness.mac.failPosts(with: ApprovalChannelError("Notifications are off."))
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        let run = try await harness.wait(for: id, .failed)
        #expect(run.error?.code == Approvals.Code.channelError)
        #expect(try await harness.approvals(of: id).map(\.state) == [.cancelled])
        await harness.runtime.stop()
    }

    @Test("an unknown channel slug fails approval_channel_unknown; a remote channel with no responder invalid_config")
    func unknownChannelAndResponders() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let unknown = try await harness.save(ApprovalHarness.flow(slug: "a", channel: "nowhere"))
        let first = try await harness.wait(for: harness.run(unknown), .failed)
        #expect(first.error?.code == Approvals.Code.channelUnknown)
        try await harness.saveSlackChannel(responders: [])
        let silent = try await harness.save(ApprovalHarness.flow(slug: "b", channel: "home-alerts"))
        let second = try await harness.wait(for: harness.run(silent), .failed)
        #expect(second.error?.code == ActionError.RunnerCode.invalidConfig)
        await harness.runtime.stop()
    }

    @Test("a credential in the question is credential_misuse and nothing is posted")
    func credentialMisuse() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow(extra: ["body": "Key: $credential:abc"]))
        let run = try await harness.wait(for: harness.run(flow), .failed)
        #expect(run.error?.code == Approvals.Code.credentialMisuse)
        #expect(await harness.mac.posted.isEmpty)
        await harness.runtime.stop()
    }

    @Test("a clicker off the responder list is refused and counted; a listed one is accepted")
    func responders() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let channel = try await harness.saveSlackChannel(responders: ["U0SAMPLE1"])
        let flow = try await harness.save(ApprovalHarness.flow(channel: "home-alerts"))
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let posted = try #require(await harness.slack.posted.first)
        #expect(posted.responders == ["U0SAMPLE1"])
        let coordinator = try #require(await harness.runtime.system?.approvals)
        let stranger = ApprovalDecision.Responder(channel: "slack", id: "U0OTHER99", name: "Sam")
        let refused = await coordinator.answer(ApprovalAnswer(
            token: posted.token, decision: .approved, responder: stranger, channelID: channel.id
        ))
        #expect(refused == .refused(allowed: ["U0SAMPLE1"]))
        #expect(await harness.runtime.status.approvals.activity.refused24h == 1)
        // A token answered under another channel's signature is a closed question.
        let wrongChannel = await coordinator.answer(ApprovalAnswer(
            token: posted.token, decision: .approved, responder: stranger,
            channelID: ApprovalChannelRecord.macChannelID
        ))
        #expect(wrongChannel == .closed(nil))
        let ana = ApprovalDecision.Responder(channel: "slack", id: "U0SAMPLE1", name: "Ana")
        let accepted = await coordinator.answer(ApprovalAnswer(
            token: posted.token, decision: .denied, responder: ana, channelID: channel.id
        ))
        guard case .accepted = accepted else {
            Issue.record("expected accepted, got \(accepted)")
            return
        }
        try await harness.wait(for: id, .succeeded)
        let ask = try #require(try await harness.executions(id).first { $0.actionSlug == "ask" })
        #expect(ask.output?["decided_by"] == ["channel": "slack", "id": "U0SAMPLE1", "name": "Ana"])
        #expect(ask.output?["channel"] == "home-alerts")
        await harness.runtime.stop()
    }

    @Test("cancel from the drawer, disabling and deleting the Flow end waiting runs with their codes")
    func cancelPaths() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        let drawer = try await harness.run(flow)
        try await harness.wait(for: drawer, .waiting)
        try await harness.runtime.cancelApproval(runID: drawer)
        #expect(try await harness.wait(for: drawer, .aborted).error?.code == "cancelled")
        #expect(try await harness.approvals(of: drawer).first?.state == .cancelled)

        let disabled = try await harness.run(flow)
        try await harness.wait(for: disabled, .waiting)
        try await harness.runtime.setEnabled(flowID: flow.id, enabled: false)
        #expect(try await harness.wait(for: disabled, .aborted).error?.code == "flow_disabled")

        let deleted = try await harness.run(flow)
        try await harness.wait(for: deleted, .waiting)
        #expect(await harness.runtime.status.approvals.activity.pending == 1)
        try await harness.runtime.deleteFlow(id: flow.id)
        #expect(await harness.mac.updates.map(\.outcome).contains(.cancelled(.flowDeleted)))
        #expect(await harness.runtime.status.approvals.activity.pending == 0)
        #expect(await harness.mac.updates.map(\.outcome).contains(.cancelled(.cancelled)))
        #expect(await harness.mac.updates.map(\.outcome).contains(.cancelled(.flowDisabled)))
        await harness.runtime.stop()
    }

    @Test("stopping the runtime leaves a waiting run waiting")
    func stopKeepsWaiting() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        await harness.runtime.stop()
        let second = harness.relaunched()
        await second.start()
        #expect(try await second.run(id)?.status == .waiting)
        await second.runtime.stop()
    }

    @Test("a channel with open questions cannot be deleted or turned off")
    func channelWithOpenQuestions() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let channel = try await harness.saveSlackChannel()
        let flow = try await harness.save(ApprovalHarness.flow(channel: "home-alerts"))
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        await #expect(throws: ApprovalRuntimeError.channelHasOpenQuestions(1)) {
            try await harness.runtime.deleteApprovalChannel(id: channel.id)
        }
        var off = channel
        off.enabled = false
        await #expect(throws: ApprovalRuntimeError.channelHasOpenQuestions(1)) {
            try await harness.runtime.saveApprovalChannel(off)
        }
        try await harness.runtime.cancelApproval(runID: id)
        try await harness.runtime.deleteApprovalChannel(id: channel.id)
        await harness.runtime.stop()
    }

    @Test("log lines carry no token, approval id, run id or Flow name")
    func logHygiene() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let token = try await harness.macToken(of: id)
        let approvalID = try #require(try await harness.approvals(of: id).first?.id)
        _ = await harness.runtime.answerApproval(fromNotification: MacApprovalAnswer(token: token, decision: .approved))
        try await harness.wait(for: id, .succeeded)
        let lines = harness.lines.all
        #expect(lines.contains("approvals: asked kind=mac"))
        #expect(lines.contains("approvals: answered kind=mac decision=approved"))
        for line in lines {
            #expect(!line.contains(token))
            #expect(!line.contains(approvalID.uuidString))
            #expect(!line.contains(id.description))
            #expect(!line.contains("Porch"))
        }
        await harness.runtime.stop()
    }

    @Test("Test this action previews the question and sends nothing")
    func preview() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        let ask = try #require(flow.action("ask"))
        let result = await harness.runtime.testAction(flowID: flow.id, actionID: ask.id)
        #expect(result.error == nil)
        #expect(result.port == .approved)
        #expect(result.output?["decision"] == "approved")
        #expect(result.output?["preview"]?["title"] == "Was that you?")
        #expect(result.output?["preview"]?["channel"] == "This Mac")
        #expect(await harness.mac.posted.isEmpty)
        await harness.runtime.stop()
    }
}
