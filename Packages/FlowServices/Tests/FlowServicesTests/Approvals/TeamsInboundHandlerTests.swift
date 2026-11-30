// TeamsInboundHandlerTests — `POST /approvals/teams` (ADR 0040 §4(d), §8) with tokens signed by a key generated in the
// test and served by a scripted transport: bad audience, issuer, expiry, kid and signature are `401`; a click is
// answered once and replied to with the refreshed card; a replay gets "Already answered"; a non-responder gets "Only
// …";
// a foreign tenant is refused; install capture records the conversation. Invented data only; nothing contacts
// Microsoft.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// Stands in for the coordinator: one question with one token and one responder; the first valid answer wins.
actor FakeTeamsCoordinator {
    let token = "tok_" + String(repeating: "b", count: 39)
    let channelID: UUID
    private(set) var answers: [ApprovalAnswer] = []
    private var row: PendingApproval

    init(channelID: UUID) {
        self.channelID = channelID
        row = PendingApproval(
            runID: RunID(), executionID: ExecutionID(), flowID: FlowID(), flowVersion: 1, channelID: channelID,
            tokenHash: Data(repeating: 1, count: 32), requestedAt: TeamsFixture.now,
            expiresAt: TeamsFixture.now.addingTimeInterval(600), responders: ["user-1"], renderedTitle: "Porch light",
            renderedBody: "Was that you?"
        )
    }

    func answer(_ answer: ApprovalAnswer) -> ApprovalAnswerResult {
        answers.append(answer)
        guard answer.token == token, answer.channelID == channelID else { return .closed(nil) }
        guard row.state == .pending else { return .closed(row) }
        guard row.responders.contains(answer.responder.id ?? "") else { return .refused(allowed: row.responders) }
        row.state = .answered
        row.decision = answer.decision
        row.decidedBy = answer.responder
        row.decidedAt = TeamsFixture.now
        return .accepted(row)
    }
}

actor InstallLog {
    private(set) var saved: [ApprovalChannelRecord] = []

    func record(_ channel: ApprovalChannelRecord) {
        saved.append(channel)
    }
}

@Suite("Teams inbound handler (ADR 0040 §4(d))")
struct TeamsInboundHandlerTests {
    let fixture = TeamsFixture.shared
    let installs = InstallLog()

    func handler() -> TeamsInboundHandler {
        let installs = installs
        return TeamsInboundHandler(
            transport: TeamsScript.keys([fixture.jwk()]), clock: ManualClock(now: TeamsFixture.now),
            recordInstall: { await installs.record($0) }
        )
    }

    func context(_ channels: [ApprovalChannelRecord], coordinator: FakeTeamsCoordinator) -> ApprovalInboundContext {
        ApprovalInboundContext(
            channels: channels, now: TeamsFixture.now, secrets: InMemorySecretStore(),
            wording: ApprovalWording(timeZone: .gmt, locale: Locale(identifier: "en_US")),
            answer: { await coordinator.answer($0) }
        )
    }

    static func activity(
        type: String = "invoke",
        token: String? = nil,
        decision: String = "approved",
        from: String = "user-1",
        tenant: String = "tenant-1",
        conversation: String = TeamsScript.conversation + ";messageid=1700000000001",
        serviceURL: String = TeamsFixture.serviceURL,
        extra: [String: JSONValue] = [:]
    ) -> JSONValue {
        var members: [String: JSONValue] = [
            "type": .string(type), "channelId": "msteams", "serviceUrl": .string(serviceURL),
            "from": ["id": "29:teams-user", "aadObjectId": .string(from), "name": "Ana"],
            "recipient": ["id": "28:bot", "name": "Sereno"],
            "conversation": ["id": .string(conversation), "tenantId": .string(tenant)],
            "channelData": ["tenant": ["id": .string(tenant)], "team": ["id": "19:team", "name": "Family"]],
        ]
        if type == "invoke" {
            members["name"] = "adaptiveCard/action"
            members["value"] = ["action": [
                "type": "Action.Execute", "verb": "approve",
                "data": ["token": .string(token ?? ""), "decision": .string(decision)],
            ]]
        }
        members.merge(extra) { _, new in new }
        return .object(members)
    }

    func request(_ activity: JSONValue, token: String? = nil) -> ApprovalInboundRequest {
        ApprovalInboundRequest(
            method: "POST", path: "/approvals/teams",
            headers: ["Authorization": "Bearer " + (token ?? fixture.token()), "Content-Type": "application/json"],
            body: HTTPResponseWriter.encode(activity)
        )
    }

    static func json(_ response: ApprovalInboundResponse) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: response.body)
    }

    // MARK: - Answers

    @Test("A click is answered and replied to with the refreshed card; a replay gets “Already answered”")
    func clickAndReplay() async {
        let channel = TeamsScript.channel()
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let handler = handler()
        let request = request(Self.activity(token: coordinator.token))
        let first = await handler.handle(request, context: context([channel], coordinator: coordinator))
        #expect(first.status == 200)
        let body = Self.json(first)
        #expect(body?["type"] == .string(TeamsCard.contentType))
        let card = body?["value"]
        #expect(card?["actions"] == nil)
        let time = ApprovalWording(timeZone: .gmt, locale: Locale(identifier: "en_US")).time(TeamsFixture.now)
        #expect(card?["body"]?[2]?["text"] == .string("Approved by Ana at \(time)"))
        let answer = await coordinator.answers.first
        #expect(answer?.decision == .approved)
        #expect(answer?.responder == ApprovalDecision.Responder(channel: "teams", id: "user-1", name: "Ana"))
        #expect(answer?.updatesMessageInResponse == false)

        let replay = await handler.handle(request, context: context([channel], coordinator: coordinator))
        #expect(replay.status == 200)
        #expect(Self.json(replay)?["type"] == .string(TeamsCard.messageType))
        #expect(Self.json(replay)?["value"] == .string("Already answered by Ana at \(time)."))
    }

    @Test("A clicker not on the list is told so, only them, and the card stays")
    func nonResponder() async {
        let channel = TeamsScript.channel()
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let response = await handler().handle(
            request(Self.activity(token: coordinator.token, from: "user-9")),
            context: context([channel], coordinator: coordinator)
        )
        #expect(response.status == 200)
        #expect(Self.json(response)?["type"] == .string(TeamsCard.messageType))
        #expect(Self.json(response)?["value"] == .string(TeamsCard.notAResponder))
    }

    @Test("An unknown token gets the closed-question message")
    func unknownToken() async {
        let channel = TeamsScript.channel()
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let response = await handler().handle(
            request(Self.activity(token: "tok_" + String(repeating: "z", count: 39))),
            context: context([channel], coordinator: coordinator)
        )
        #expect(Self.json(response)?["value"] == "This question is no longer open.")
    }

    @Test("A Deny click and an Action.Submit fallback click are answered")
    func denyAndSubmit() async {
        let channel = TeamsScript.channel()
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let submit = Self.activity(type: "message", extra: [
            "value": ["token": .string(coordinator.token), "decision": "denied"],
        ])
        let response = await handler().handle(request(submit), context: context([channel], coordinator: coordinator))
        #expect(response.status == 200)
        #expect(response.body.isEmpty)
        #expect(await coordinator.answers.first?.decision == .denied)
        #expect(await installs.saved.isEmpty)
    }

    @Test("With two Teams channels of one bot, the click reaches the one that owns the question")
    func twoChannels() async {
        let mine = TeamsScript.channel()
        let other = TeamsScript.channel(["conversation_id": "19:other@thread.tacv2"])
        let coordinator = FakeTeamsCoordinator(channelID: mine.id)
        let response = await handler().handle(
            request(Self.activity(token: coordinator.token)), context: context([other, mine], coordinator: coordinator)
        )
        #expect(Self.json(response)?["type"] == .string(TeamsCard.contentType))
        #expect(await coordinator.answers.map(\.channelID) == [mine.id])
    }

    @Test("A malformed click is 400")
    func malformedClick() async {
        let channel = TeamsScript.channel()
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let response = await handler().handle(
            request(Self.activity(token: coordinator.token, decision: "timed_out")),
            context: context([channel], coordinator: coordinator)
        )
        #expect(response.status == 400)
        #expect(await coordinator.answers.isEmpty)
    }

    // MARK: - Refusals

    @Test("Bad token: missing, wrong audience, issuer, expired, unknown kid, other key, serviceUrl → 401, nothing done")
    func refusals() async {
        let channel = TeamsScript.channel()
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let activity = Self.activity(token: coordinator.token)
        let tokens = [
            fixture.token(claims: TeamsFixture.claims(aud: "another-app")),
            fixture.token(claims: TeamsFixture.claims(iss: "https://login.example.test")),
            fixture.token(claims: TeamsFixture.claims(exp: TeamsFixture.now.addingTimeInterval(-600))),
            fixture.token(kid: "unknown-kid"),
            TeamsFixture.other.token(),
            fixture.token(claims: TeamsFixture.claims(serviceURL: "https://evil.example.test/")),
            "not-a-jwt",
        ]
        let handler = handler()
        for token in tokens {
            let response = await handler.handle(
                request(activity, token: token), context: context([channel], coordinator: coordinator)
            )
            #expect(response.status == 401)
            #expect(response.body.isEmpty)
        }
        var unsigned = request(activity)
        unsigned.headers["authorization"] = nil
        #expect(await handler.handle(unsigned, context: context([channel], coordinator: coordinator)).status == 401)
        #expect(await coordinator.answers.isEmpty)
        #expect(await installs.saved.isEmpty)
    }

    @Test("A key not endorsed for msteams is 401")
    func endorsement() async {
        let channel = TeamsScript.channel()
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let handler = TeamsInboundHandler(
            transport: TeamsScript.keys([fixture.jwk(endorsements: ["webchat"])]),
            clock: ManualClock(now: TeamsFixture.now)
        )
        let response = await handler.handle(
            request(Self.activity(token: coordinator.token)), context: context([channel], coordinator: coordinator)
        )
        #expect(response.status == 401)
    }

    @Test("An activity from another tenant than the configured or pinned one is 403")
    func tenant() async {
        let configured = TeamsScript.channel(["tenant_id": "tenant-1"])
        let pinned = TeamsScript.channel(["install_tenant_id": "tenant-1"])
        for channel in [configured, pinned] {
            let coordinator = FakeTeamsCoordinator(channelID: channel.id)
            let response = await handler().handle(
                request(Self.activity(token: coordinator.token, tenant: "tenant-2")),
                context: context([channel], coordinator: coordinator)
            )
            #expect(response.status == 403)
            #expect(await coordinator.answers.isEmpty)
        }
    }

    // MARK: - Install capture

    @Test("The bot added to a team connects a channel that has no install yet")
    func installCapture() async {
        let channel = TeamsScript.channel(installed: false)
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let update = Self.activity(
            type: "conversationUpdate", conversation: "19:general@thread.tacv2",
            extra: ["membersAdded": [["id": "28:bot"]]]
        )
        let response = await handler().handle(request(update), context: context([channel], coordinator: coordinator))
        #expect(response.status == 200)
        let saved = await installs.saved
        #expect(saved.count == 1)
        #expect(saved.first?.id == channel.id)
        let config = saved.first?.config ?? .null
        #expect(TeamsInstall(config: config) == TeamsInstall(
            conversationID: "19:general@thread.tacv2", serviceURL: TeamsFixture.serviceURL,
            conversationName: "Family", tenantID: "tenant-1"
        ))
        #expect(TeamsInstall.connectionSentence(config: config) == "Connected to Family")
        #expect(config["app_id"] == .string(TeamsFixture.appID))
    }

    @Test("Moving: the bot added elsewhere moves the only channel; other activities only refresh, never move")
    func installMove() async {
        let channel = TeamsScript.channel(["install_tenant_id": "tenant-1"])
        let coordinator = FakeTeamsCoordinator(channelID: channel.id)
        let handler = handler()
        let message = Self.activity(type: "message", conversation: "19:elsewhere@thread.tacv2")
        _ = await handler.handle(request(message), context: context([channel], coordinator: coordinator))
        #expect(await installs.saved.isEmpty)

        let same = Self.activity(type: "message", conversation: TeamsScript.conversation)
        _ = await handler.handle(request(same), context: context([channel], coordinator: coordinator))
        #expect(await installs.saved.count == 1)
        #expect(await installs.saved.last?.config[TeamsInstall.conversationNameKey] == "Family")

        let added = Self.activity(
            type: "conversationUpdate", conversation: "19:elsewhere@thread.tacv2",
            extra: ["membersAdded": [["id": "28:bot"]]]
        )
        _ = await handler.handle(request(added), context: context([channel], coordinator: coordinator))
        #expect(await installs.saved.count == 2)
        #expect(await installs.saved.last?.config["conversation_id"] == "19:elsewhere@thread.tacv2")
    }
}
