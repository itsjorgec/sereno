// ApprovalChannelsQATests — security QA of the Slack, Discord and Teams channels (ADR 0040 §4, §8): two Slack channels
// sharing one Slack app's signing secret, a Teams install moved by someone who is not a responder, and an install
// capture saved over a channel the user turned off or deleted while the request was in flight. Invented data only.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// A coordinator that owns one token for one channel: any other channel id is a closed, unknown question.
actor OneChannelCoordinator {
    let channelID: UUID
    private(set) var answers: [ApprovalAnswer] = []
    private(set) var replies: [String] = []

    init(channelID: UUID) {
        self.channelID = channelID
    }

    func answer(_ answer: ApprovalAnswer) -> ApprovalAnswerResult {
        answers.append(answer)
        return answer.channelID == channelID ? .accepted(PendingApproval.sample()) : .closed(nil)
    }

    func reply(_ reply: ApprovalEphemeralReply) {
        replies.append(reply.text)
    }
}

@Suite("Approval channels security QA (ADR 0040 §4, §8)", .timeLimit(.minutes(1)))
struct ApprovalChannelsQATests {
    // MARK: - Slack: one app, several channels

    static func slackContext(
        _ channels: [ApprovalChannelRecord], coordinator: OneChannelCoordinator
    ) -> ApprovalInboundContext {
        ApprovalInboundContext(
            channels: channels, now: SlackInboundHandlerTests.now,
            secrets: InMemorySecretStore(["slack_approvals_signing": SlackTest.signingSecret]),
            wording: SlackTest.wording,
            answer: { await coordinator.answer($0) }, reply: { reply, _ in await coordinator.reply(reply) }
        )
    }

    @Test("two Slack channels of one app (one signing secret): a click on the second's question is answered")
    func slackSharedSigningSecret() async {
        let first = SlackTest.channel(config: ["channel_id": "C0FIRST"])
        let second = SlackTest.channel(config: ["channel_id": "C0SAMPLE"])
        for order in [[first, second], [second, first]] {
            let coordinator = OneChannelCoordinator(channelID: second.id)
            let request = SlackInboundHandlerTests.request(
                SlackInboundHandlerTests.form(SlackInboundHandlerTests.payload())
            )
            let response = await SlackInboundHandler().handle(
                request, context: Self.slackContext(order, coordinator: coordinator)
            )
            #expect(response.status == 200)
            await response.afterResponse?()
            #expect(await coordinator.answers.last?.channelID == second.id)
            #expect(await coordinator.replies.isEmpty, "an accepted click is not told the question is closed")
        }
    }

    @Test("a Slack click from a channel no config names still reaches the channel that owns the token")
    func slackSharedSecretUnknownChannel() async {
        let first = SlackTest.channel(config: ["channel_id": "C0FIRST"])
        let second = SlackTest.channel(config: ["channel_id": "C0SECOND"])
        let coordinator = OneChannelCoordinator(channelID: second.id)
        let request = SlackInboundHandlerTests
            .request(SlackInboundHandlerTests.form(SlackInboundHandlerTests.payload()))
        let response = await SlackInboundHandler().handle(
            request, context: Self.slackContext([first, second], coordinator: coordinator)
        )
        await response.afterResponse?()
        #expect(await coordinator.answers.map(\.channelID) == [first.id, second.id])
        #expect(await coordinator.replies.isEmpty)
    }

    // MARK: - Teams: who may move an install

    func teamsHandler(_ installs: InstallLog) -> TeamsInboundHandler {
        TeamsInboundHandler(
            transport: TeamsScript.keys([TeamsFixture.shared.jwk()]), clock: ManualClock(now: TeamsFixture.now),
            recordInstall: { await installs.record($0) }
        )
    }

    func teamsContext(_ channels: [ApprovalChannelRecord]) -> ApprovalInboundContext {
        ApprovalInboundContext(
            channels: channels, now: TeamsFixture.now, secrets: InMemorySecretStore(),
            answer: { _ in .closed(nil) }
        )
    }

    func teamsRequest(_ activity: JSONValue) -> ApprovalInboundRequest {
        ApprovalInboundRequest(
            method: "POST", path: "/approvals/teams",
            headers: ["Authorization": "Bearer " + TeamsFixture.shared.token(), "Content-Type": "application/json"],
            body: HTTPResponseWriter.encode(activity)
        )
    }

    @Test("a tenant member who is not a responder cannot move an installed Teams channel to their own chat")
    func teamsMoveByNonResponder() async {
        let channel = TeamsScript.channel(["install_tenant_id": "tenant-1"])
        let installs = InstallLog()
        let handler = teamsHandler(installs)
        let added = TeamsInboundHandlerTests.activity(
            type: "conversationUpdate", from: "intruder", conversation: "a:personal-chat-of-intruder",
            extra: ["membersAdded": [["id": "28:bot"]]]
        )
        _ = await handler.handle(teamsRequest(added), context: teamsContext([channel]))
        let installed = TeamsInboundHandlerTests.activity(
            type: "installationUpdate", from: "intruder", conversation: "a:personal-chat-of-intruder",
            extra: ["action": "add"]
        )
        _ = await handler.handle(teamsRequest(installed), context: teamsContext([channel]))
        #expect(await installs.saved.isEmpty, "questions would go where no responder sees them")

        let byResponder = TeamsInboundHandlerTests.activity(
            type: "conversationUpdate", from: "user-1", conversation: "19:elsewhere@thread.tacv2",
            extra: ["membersAdded": [["id": "28:bot"]]]
        )
        _ = await handler.handle(teamsRequest(byResponder), context: teamsContext([channel]))
        #expect(await installs.saved.last?.config["conversation_id"] == "19:elsewhere@thread.tacv2")
    }

    @Test("an activity that names no tenant connects nothing, so every install is pinned to its tenant")
    func teamsInstallWithoutTenant() async {
        let channel = TeamsScript.channel(installed: false)
        let installs = InstallLog()
        let added = TeamsInboundHandlerTests.activity(
            type: "conversationUpdate", conversation: "19:abc@thread.tacv2",
            extra: [
                "membersAdded": [["id": "28:bot"]],
                "conversation": ["id": "19:abc@thread.tacv2"],
                "channelData": ["team": ["id": "19:team", "name": "Family"]],
            ]
        )
        _ = await teamsHandler(installs).handle(teamsRequest(added), context: teamsContext([channel]))
        #expect(await installs.saved.isEmpty)
    }

    // MARK: - Install capture against the stored channel

    static func teamsRecord() -> ApprovalChannelRecord {
        ApprovalChannelRecord(
            slug: "teams-home", kind: .teams, name: "Home",
            config: ["app_id": "00000000-0000-0000-0000-00000000a99a", "responders": ["user-1"]]
        )
    }

    static func captured(_ record: ApprovalChannelRecord) -> ApprovalChannelRecord {
        var copy = record
        copy.config = TeamsInstall(
            conversationID: "19:abc@thread.tacv2", serviceURL: "https://smba.example.test/amer/",
            conversationName: "Family", tenantID: "tenant-1"
        ).applied(to: record.config)
        return copy
    }

    @Test("an install captured for a channel deleted meanwhile does not bring it back")
    func installAfterDelete() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let saved = try await harness.runtime.saveApprovalChannel(Self.teamsRecord())
        try await harness.runtime.deleteApprovalChannel(id: saved.id)
        await harness.runtime.recordApprovalInstall(Self.captured(saved))
        #expect(try await harness.runtime.approvalChannels().contains { $0.id == saved.id } == false)
        await harness.runtime.stop()
    }

    @Test("an install captured for a channel turned off or edited meanwhile keeps the user's change")
    func installAfterEdit() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let snapshot = try await harness.runtime.saveApprovalChannel(Self.teamsRecord())
        var edited = snapshot
        edited.enabled = false
        edited.config = ["app_id": "00000000-0000-0000-0000-00000000a99a", "responders": ["user-2"]]
        try await harness.runtime.saveApprovalChannel(edited)
        await harness.runtime.recordApprovalInstall(Self.captured(snapshot))
        let stored = try #require(try await harness.runtime.approvalChannels().first { $0.id == snapshot.id })
        #expect(stored.enabled == false)
        #expect(stored.config["responders"] == ["user-2"])

        edited.enabled = true
        try await harness.runtime.saveApprovalChannel(edited)
        await harness.runtime.recordApprovalInstall(Self.captured(snapshot))
        let installed = try #require(try await harness.runtime.approvalChannels().first { $0.id == snapshot.id })
        #expect(installed.enabled)
        #expect(installed.config["responders"] == ["user-2"])
        #expect(installed.config["conversation_id"] == "19:abc@thread.tacv2")
        #expect(installed.config["install_tenant_id"] == "tenant-1")
        await harness.runtime.stop()
    }
}
