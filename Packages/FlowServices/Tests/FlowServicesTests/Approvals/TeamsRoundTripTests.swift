// TeamsRoundTripTests — the Teams channel through a real AppRuntime and the loopback approvals listener (ADR 0040
// §4(d), §5): the bot's install activity saves the conversation into the channel (install capture via
// `saveApprovalChannel`), after which a Flow's question is posted to it as a card, and a signed click resumes the run.
// A scripted transport stands in for Microsoft; invented data only.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Teams round trip (ADR 0040 §4(d))", .timeLimit(.minutes(1)))
struct TeamsRoundTripTests {
    static let activities =
        "https://smba.trafficmanager.net/amer/v3/conversations/19%3Ageneral%40thread.tacv2/activities"

    @Test("install activity → channel connected → question posted as a card → click approves the run")
    func installThenPost() async throws {
        let clock = ManualClock(now: TeamsFixture.now)
        let transport = TeamsScript.keys([TeamsFixture.shared.jwk()])
        await transport.answer(
            .init(method: "POST", url: TeamsScript.tenantToken),
            with: TeamsScript.json(["access_token": "at-1", "expires_in": 3600])
        )
        await transport.answer(
            .init(method: "POST", url: Self.activities),
            with: TeamsScript.json(["id": "1700000000001"])
        )
        await transport.answer(
            .init(method: "PUT", url: Self.activities + "/1700000000001"),
            with: TeamsScript.json(["id": "1700000000001"])
        )
        let secrets = InMemorySecretStore(["teams_approvals": "test-password-not-real"])
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(
                databaseURL: ApprovalHarness.temporaryDatabase(),
                webhook: WebhookServerConfiguration(port: 0),
                approvals: ApprovalServerConfiguration(port: 0),
                approvalsLog: { _ in }
            ),
            backends: [],
            clock: clock,
            notificationChannels: [RecordingNotificationChannel()],
            transport: transport,
            secrets: { _ in secrets },
            approvalChannels: [RecordingApprovalChannel(kind: .mac)]
        )
        await runtime.start()
        let channel = try await runtime.saveApprovalChannel(TeamsScript.channel(installed: false))
        #expect(await runtime.approvalChannelReadiness(channel) == .needsTeamsInstall)
        guard case let .listening(port) = await runtime.status.approvals.listener else {
            await withKnownIssue("loopback listener could not bind") { Issue.record("listener unavailable") }
            await runtime.stop()
            return
        }

        // The bot is added to a team: Teams says hello and the channel is connected.
        let hello = TeamsInboundHandlerTests.activity(
            type: "conversationUpdate", conversation: "19:general@thread.tacv2",
            extra: ["membersAdded": [["id": "28:bot"]]]
        )
        let installed = try await Self.send(hello, port: port)
        #expect(installed.status == 200)
        let saved = try #require(try await runtime.approvalChannels().first { $0.id == channel.id })
        #expect(TeamsInstall.connectionSentence(config: saved.config) == "Connected to Family")
        #expect(await runtime.approvalChannelReadiness(saved) != .needsTeamsInstall)

        // A Flow asks in the channel: the card goes to the captured conversation.
        let repository = try #require(await runtime.flowRepository)
        let flow = try await repository.save(ApprovalHarness.flow(channel: "teams-home"), at: clock.now)
        await runtime.apply(flow: flow)
        let id = try await runtime.runFlow(flowID: flow.id)
        let runs = try #require(await runtime.runRepository)
        try await poll("run waiting") { try await runs.run(id: id)?.status == .waiting }
        let post = try #require(await transport.requests.last { $0.url?.absoluteString == Self.activities })
        #expect(post.value(forHTTPHeaderField: "Authorization") == "Bearer at-1")
        let card = try JSONDecoder()
            .decode(JSONValue.self, from: #require(post.httpBody))["attachments"]?[0]?["content"]
        let token = try #require(card?["actions"]?[0]?["data"]?["token"]?.stringValue)

        // The responder clicks Approve: the refreshed card comes back and the run goes on.
        let click = TeamsInboundHandlerTests.activity(
            token: token, conversation: "19:general@thread.tacv2;messageid=1700000000001"
        )
        let answered = try await Self.send(click, port: port)
        #expect(answered.status == 200)
        let reply = try JSONDecoder().decode(JSONValue.self, from: answered.body)
        #expect(reply["type"] == .string(TeamsCard.contentType))
        try await poll("run succeeded") { try await runs.run(id: id)?.status == .succeeded }
        await runtime.stop()
    }

    static func send(_ activity: JSONValue, port: UInt16) async throws -> HTTPResult {
        try await WebhookClient.send(
            port: port, path: "/approvals/teams",
            headers: [
                "Authorization": "Bearer " + TeamsFixture.shared.token(),
                "Content-Type": "application/json",
            ],
            body: HTTPResponseWriter.encode(activity)
        )
    }
}
