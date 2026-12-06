// ApprovalSecurityQATests — the QA wave 3 findings on the approvals core (ADR 0040 §3, §5, §6, §8), each pinned: the
// responder list never fails open, a handler can answer only for its own channels, a clock set back does not shut the
// listener, a token pasted where a credential name belongs never reaches a backup, and no save or restore strands open
// questions. Invented data only.

import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Approvals security QA (ADR 0040 §3, §5, §6, §8)", .timeLimit(.minutes(1)))
struct ApprovalSecurityQATests {
    static let stranger = ApprovalDecision.Responder(channel: "slack", id: "U0OTHER99", name: "Sam")

    @Test("the responder list still applies when the question's channel row is gone (no fail-open to 'mac')")
    func respondersWithoutChannelRow() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let channel = try await harness.saveSlackChannel(responders: ["U0SAMPLE1"])
        let flow = try await harness.save(ApprovalHarness.flow(channel: "home-alerts"))
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let posted = try #require(await harness.slack.posted.first)
        // The row disappears under the open question (a store that cannot read it behaves the same).
        let database = try #require(await harness.runtime.database)
        try await ApprovalChannelRepository(database: database).delete(id: channel.id)
        let coordinator = try #require(await harness.runtime.system?.approvals)
        let result = await coordinator.answer(ApprovalAnswer(
            token: posted.token, decision: .approved, responder: Self.stranger, channelID: channel.id
        ))
        #expect(result == .refused(allowed: ["U0SAMPLE1"]))
        #expect(try await harness.run(id)?.status == .waiting)
        await harness.runtime.stop()
    }

    @Test("a handler's answer is limited to the enabled channels of its kind: a Mac question is closed to it")
    func handlerScopedToItsChannels() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        try await harness.saveSlackChannel()
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let token = try await harness.macToken(of: id)
        let context = try #require(await harness.runtime.approvalContext(.slack))
        let result = await context.answer(ApprovalAnswer(
            token: token, decision: .approved, responder: Self.stranger, channelID: ApprovalChannelRecord.macChannelID
        ))
        #expect(result == .closed(nil))
        #expect(try await harness.approvals(of: id).first?.state == .pending)
        #expect(try await harness.run(id)?.status == .waiting)
        await harness.runtime.stop()
    }

    @Test("a clock set back does not hold the rate window shut")
    func rateWindowClockSetBack() {
        let later = ApprovalHarness.t0.addingTimeInterval(86400)
        var window = ApprovalRateWindow(limit: 2)
        let admitted = [window.admit(at: later), window.admit(at: later), window.admit(at: later)]
        #expect(admitted == [true, true, false])
        // The clock is corrected a day back: the window starts again rather than refusing for a day.
        let afterSetBack = window.admit(at: ApprovalHarness.t0)
        #expect(afterSetBack)
    }

    @Test("a token pasted into bot_token or signing_secret is masked in the backup, everywhere in it")
    func pastedTokenNotInBackup() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        // Assembled at runtime so GitHub push protection doesn't flag a fake token.
        let pastedToken = [
            "xoxb",
            String(repeating: "0", count: 10),
            String(repeating: "1", count: 13),
            "AbCdEfGhIjKlMnOpQrStUvWx",
        ]
        .joined(separator: "-")
        let pastedSecret = "0123456789abcdef0123456789abcdef"
        try await harness.runtime.saveApprovalChannel(ApprovalChannelRecord(
            slug: "home-alerts", kind: .slack, name: "Home alerts",
            config: [
                "channel_id": "C0SAMPLE", "bot_token": .string(pastedToken), "signing_secret": .string(pastedSecret),
                "responders": ["U0SAMPLE1"],
            ]
        ))
        try await harness.runtime.saveApprovalChannel(ApprovalChannelRecord(
            slug: "named", kind: .slack, name: "Named", enabled: false,
            config: ["channel_id": "C0SAMPLE2", "bot_token": "slack_approvals", "responders": ["U0SAMPLE1"]]
        ))
        let backup = try await harness.runtime.backupDocument(appVersion: "0.3.0")
        let text = try String(bytes: BackupDocument.encode(backup), encoding: .utf8) ?? ""
        #expect(!text.contains(pastedToken))
        #expect(!text.contains(pastedSecret))
        #expect(backup.approvalChannels.first { $0.slug == "named" }?.config["bot_token"] == "slack_approvals")
        await harness.runtime.stop()
    }

    @Test("a channel with open questions keeps its kind on save, and a restore cannot remove, disable or re-kind it")
    func noStrandedQuestions() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let channel = try await harness.saveSlackChannel()
        let flow = try await harness.save(ApprovalHarness.flow(channel: "home-alerts"))
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)

        var rekinded = channel
        rekinded.kind = .discord
        await #expect(throws: ApprovalRuntimeError.channelHasOpenQuestions(1)) {
            try await harness.runtime.saveApprovalChannel(rekinded)
        }
        let without = BackupDocument(
            exportedAt: ApprovalHarness.t0, appVersion: "0.3.0",
            approvalChannels: [.init(slug: "other", kind: "slack", name: "Other")]
        )
        let disabled = BackupDocument(
            exportedAt: ApprovalHarness.t0, appVersion: "0.3.0",
            approvalChannels: [.init(slug: "home-alerts", kind: "slack", name: "Home alerts", enabled: false)]
        )
        let discord = BackupDocument(
            exportedAt: ApprovalHarness.t0, appVersion: "0.3.0",
            approvalChannels: [.init(slug: "home-alerts", kind: "discord", name: "Home alerts")]
        )
        for backup in [without, disabled, discord] {
            await #expect(throws: ApprovalRuntimeError.channelHasOpenQuestions(1)) {
                try await harness.runtime.restoreApprovalChannels(from: backup)
            }
        }
        #expect(try await harness.runtime.approvalChannels().map(\.id).contains(channel.id))
        // The same channel, still on and still Slack, restores; the Mac row is kept when the backup has none.
        let same = BackupDocument(
            exportedAt: ApprovalHarness.t0, appVersion: "0.3.0",
            approvalChannels: [.init(
                slug: "home-alerts",
                kind: "slack",
                name: "Renamed",
                config: channel.config
                    .objectValue ?? [:]
            )]
        )
        #expect(try await harness.runtime.restoreApprovalChannels(from: same) == 2)
        await harness.runtime.stop()
    }
}
