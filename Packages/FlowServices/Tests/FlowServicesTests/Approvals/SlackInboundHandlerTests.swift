// SlackInboundHandlerTests — `POST /approvals/slack` (ADR 0040 §4(b), §5, §8): the signature check before parsing
// (valid, wrong secret, stale, one byte altered, missing headers), the empty 200 with the click resolved afterwards,
// the right channel when two are enabled, refused responders and replays answered only to the clicker, form-encoding
// edge cases, ignored payload types, and one round trip over the real loopback listener. Invented data only.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// What the handler handed the coordinator and the reply path.
actor SlackInboundLog {
    private(set) var answers: [ApprovalAnswer] = []
    private(set) var replies: [(text: String, replyRef: JSONValue)] = []
    private var results: [ApprovalAnswerResult]

    init(results: [ApprovalAnswerResult] = []) {
        self.results = results
    }

    func answer(_ answer: ApprovalAnswer) -> ApprovalAnswerResult {
        answers.append(answer)
        return results.isEmpty ? .closed(nil) : results.removeFirst()
    }

    func reply(_ reply: ApprovalEphemeralReply, _ replyRef: JSONValue) {
        replies.append((reply.text, replyRef))
    }
}

@Suite("Slack inbound handler (ADR 0040 §4(b), §5, §8)")
struct SlackInboundHandlerTests {
    static let now = SlackTest.requestedAt
    static let stamp = String(Int(now.timeIntervalSince1970))
    static let token = ApprovalToken.generate()

    static func payload(
        type: String = "block_actions",
        action: String = "approve",
        value: String = token,
        user: JSONValue = ["id": "U0SAMPLE1", "username": "ana", "name": "ana"],
        responseURL: String = SlackTest.responseURL
    ) -> JSONValue {
        [
            "type": .string(type), "user": user, "response_url": .string(responseURL),
            "channel": ["id": "C0SAMPLE", "name": "home"],
            "actions": [[
                "action_id": .string(action),
                "block_id": "sereno_approval",
                "value": .string(value),
                "type": "button",
                "text": ["type": "plain_text", "text": "Approve & go"],
            ]],
        ]
    }

    /// `payload=<JSON>`, every byte but letters and digits percent-escaped (what Slack sends).
    static func form(_ json: JSONValue, spacesAsPlus: Bool = false) -> Data {
        let text = String(bytes: HTTPResponseWriter.encode(json), encoding: .utf8) ?? ""
        var escaped = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        if spacesAsPlus {
            escaped = escaped.replacingOccurrences(of: "%20", with: "+")
        }
        return Data("payload=\(escaped)".utf8)
    }

    static func request(
        _ body: Data,
        secret: String = SlackTest.signingSecret,
        timestamp: String = stamp,
        signature: String? = nil,
        omit: Set<String> = []
    ) -> ApprovalInboundRequest {
        var headers = [
            "Content-Type": "application/x-www-form-urlencoded",
            "X-Slack-Request-Timestamp": timestamp,
            "X-Slack-Signature": signature ?? SlackSignature.signature(
                secret: secret,
                timestamp: timestamp,
                body: body
            ),
        ]
        for name in omit {
            headers[name] = nil
        }
        return ApprovalInboundRequest(method: "POST", path: "/approvals/slack", headers: headers, body: body)
    }

    static func context(
        _ log: SlackInboundLog,
        channels: [ApprovalChannelRecord] = [SlackTest.channel()],
        secrets: [String: String] = ["slack_approvals_signing": SlackTest.signingSecret],
        now: Date = now
    ) -> ApprovalInboundContext {
        ApprovalInboundContext(
            channels: channels, now: now, secrets: InMemorySecretStore(secrets), wording: SlackTest.wording,
            answer: { await log.answer($0) }, reply: { await log.reply($0, $1) }
        )
    }

    /// Handles `request`, checks the ack is an empty 200 or `status`, and runs the after-response work.
    @discardableResult
    static func handle(
        _ request: ApprovalInboundRequest, _ context: ApprovalInboundContext, expect status: Int = 200
    ) async -> ApprovalInboundResponse {
        let response = await SlackInboundHandler().handle(request, context: context)
        #expect(response.status == status)
        await response.afterResponse?()
        return response
    }

    // MARK: - Signature

    @Test("a signed click is acknowledged with an empty 200 before it is resolved, then answered")
    func validClick() async throws {
        let log = SlackInboundLog(results: [.accepted(PendingApproval.sample())])
        let channel = SlackTest.channel()
        let response = await SlackInboundHandler().handle(
            Self.request(Self.form(Self.payload())), context: Self.context(log, channels: [channel])
        )
        #expect(response.status == 200)
        #expect(response.body.isEmpty)
        #expect(await log.answers.isEmpty, "nothing is resolved before the ack is sent")
        await response.afterResponse?()
        let answer = try #require(await log.answers.first)
        #expect(answer.token == Self.token)
        #expect(answer.decision == .approved)
        #expect(answer.responder == ApprovalDecision.Responder(channel: "slack", id: "U0SAMPLE1", name: "ana"))
        #expect(answer.channelID == channel.id)
        #expect(answer.replyRef == .string(SlackTest.responseURL))
        #expect(!answer.updatesMessageInResponse)
        #expect(await log.replies.isEmpty, "an accepted click gets no ephemeral reply; the message is updated")
    }

    @Test("Deny maps to denied")
    func deny() async {
        let log = SlackInboundLog()
        await Self.handle(Self.request(Self.form(Self.payload(action: "deny"))), Self.context(log))
        #expect(await log.answers.first?.decision == .denied)
    }

    @Test("unsigned, wrongly signed, stale, future, malformed or altered requests are 401 and never parsed")
    func signatureFailures() async {
        let body = Self.form(Self.payload())
        var altered = body
        altered[altered.count / 2] ^= 0x01
        let staleStamp = String(Int(Self.now.timeIntervalSince1970) - 301)
        let futureStamp = String(Int(Self.now.timeIntervalSince1970) + 301)
        let good = SlackSignature.signature(secret: SlackTest.signingSecret, timestamp: Self.stamp, body: body)
        let requests: [ApprovalInboundRequest] = [
            Self.request(body, secret: "wrong-secret"),
            Self.request(body, timestamp: staleStamp),
            Self.request(body, timestamp: futureStamp),
            Self.request(body, timestamp: "17950O0000"),
            Self.request(altered, signature: good),
            Self.request(body, signature: "v1=" + good.dropFirst(3)),
            Self.request(body, signature: String(good.dropLast())),
            Self.request(body, omit: ["X-Slack-Signature"]),
            Self.request(body, omit: ["X-Slack-Request-Timestamp"]),
            Self.request(Data(), signature: good),
        ]
        for request in requests {
            let log = SlackInboundLog()
            let response = await Self.handle(request, Self.context(log), expect: 401)
            #expect(response.body.isEmpty)
            #expect(response.afterResponse == nil)
            #expect(await log.answers.isEmpty)
        }
    }

    @Test("a timestamp exactly 300 s old still verifies")
    func windowEdge() async {
        let log = SlackInboundLog()
        let stamp = String(Int(Self.now.timeIntervalSince1970) - 300)
        await Self.handle(Self.request(Self.form(Self.payload()), timestamp: stamp), Self.context(log))
        #expect(await log.answers.count == 1)
    }

    @Test("with two Slack channels the answer names the one whose signing secret verified it")
    func twoChannels() async {
        let first = SlackTest.channel(config: ["signing_secret": "first_signing"])
        let second = SlackTest.channel(config: ["signing_secret": "second_signing"])
        let disabled = {
            var record = SlackTest.channel(config: ["signing_secret": "third_signing"])
            record.enabled = false
            return record
        }()
        let secrets = [
            "first_signing": "first-secret",
            "second_signing": "second-secret",
            "third_signing": "third-secret",
        ]
        let log = SlackInboundLog()
        let context = Self.context(log, channels: [first, second, disabled], secrets: secrets)
        await Self.handle(Self.request(Self.form(Self.payload()), secret: "second-secret"), context)
        #expect(await log.answers.first?.channelID == second.id)
        await Self.handle(Self.request(Self.form(Self.payload()), secret: "third-secret"), context, expect: 401)
        #expect(await log.answers.count == 1)
    }

    @Test("a channel whose signing secret is missing from Credentials verifies nothing")
    func missingSecret() async {
        let log = SlackInboundLog()
        await Self.handle(Self.request(Self.form(Self.payload())), Self.context(log, secrets: [:]), expect: 401)
        #expect(await log.answers.isEmpty)
    }

    // MARK: - Answers

    @Test("a clicker off the list gets “Only … can answer this.” through response_url; the message stays")
    func refusedResponder() async throws {
        let log = SlackInboundLog(results: [.refused(allowed: ["U0SAMPLE1", "U0SAMPLE2"])])
        await Self.handle(
            Self.request(Self.form(Self.payload(user: ["id": "U0OTHER", "username": "sam"]))), Self.context(log)
        )
        #expect(await log.answers.first?.responder.id == "U0OTHER")
        let reply = try #require(await log.replies.first)
        #expect(reply.text == "Only <@U0SAMPLE1> or <@U0SAMPLE2> can answer this.")
        #expect(reply.replyRef == .string(SlackTest.responseURL))
    }

    @Test("a replayed click is answered “Already answered …” only to the clicker and changes nothing")
    func replay() async {
        let decidedAt = Self.now.addingTimeInterval(30)
        let answered = PendingApproval.sample(
            state: .answered, decision: .approved,
            decidedBy: .init(channel: "slack", id: "U0SAMPLE1", name: "ana"), decidedAt: decidedAt
        )
        let log = SlackInboundLog(results: [.accepted(answered), .closed(answered)])
        let request = Self.request(Self.form(Self.payload()))
        await Self.handle(request, Self.context(log))
        await Self.handle(request, Self.context(log))
        #expect(await log.answers.count == 2)
        let replies = await log.replies
        #expect(replies.count == 1)
        #expect(replies.first?.text == "Already answered by ana at \(SlackTest.wording.time(decidedAt)).")
    }

    @Test("an unknown token or a timed-out question reads “This question is no longer open.”")
    func closedUnknown() async {
        let log = SlackInboundLog(results: [.closed(nil)])
        await Self.handle(Self.request(Self.form(Self.payload(value: "not-a-token"))), Self.context(log))
        #expect(await log.answers.first?.token == "not-a-token")
        #expect(await log.replies.map(\.text) == ["This question is no longer open."])
    }

    @Test("a click without response_url is still answered; no reply is attempted")
    func noResponseURL() async {
        var payload = Self.payload()
        if case var .object(fields) = payload {
            fields["response_url"] = nil
            payload = .object(fields)
        }
        let log = SlackInboundLog(results: [.closed(nil)])
        await Self.handle(Self.request(Self.form(payload)), Self.context(log))
        #expect(await log.answers.first?.replyRef == nil)
        #expect(await log.replies.isEmpty)
    }

    // MARK: - Payload parsing

    @Test("form encoding: + as a space, %2B as a plus, extra fields and any field order")
    func formEncoding() async throws {
        let payload = Self.payload(user: ["id": "U0SAMPLE1", "name": "ana maria+1"])
        let encoded = try #require(String(bytes: Self.form(payload, spacesAsPlus: true), encoding: .utf8))
        #expect(encoded.contains("+"))
        let body = Data(("token=legacy&" + encoded + "&trigger_id=1.2.3").utf8)
        let log = SlackInboundLog()
        await Self.handle(Self.request(body), Self.context(log))
        let answer = try #require(await log.answers.first)
        #expect(answer.responder.name == "ana maria+1")
        #expect(answer.token == Self.token)
    }

    @Test("FormURLEncoded decodes pairs and refuses bad escapes")
    func formDecoder() throws {
        let pairs = try #require(FormURLEncoded.decode("a=1&b=x+y%2Bz&&c=&d&e=%E2%9C%93"))
        #expect(pairs.map(\.name) == ["a", "b", "c", "d", "e"])
        #expect(pairs.map(\.value) == ["1", "x y+z", "", "", "✓"])
        #expect(FormURLEncoded.decode("payload=%7") == nil)
        #expect(FormURLEncoded.decode("payload=%zz") == nil)
        #expect(FormURLEncoded.decode("payload=%FF%FE") == nil)
    }

    @Test("a signed body that is not a Slack payload is 400 and resolves nothing", arguments: [
        "payload=%7", "payload=not-json", "nothing=here", "payload=%5B1%2C2%5D", "{not json",
    ])
    func malformed(_ text: String) async {
        let log = SlackInboundLog()
        let response = await Self.handle(Self.request(Data(text.utf8)), Self.context(log), expect: 400)
        #expect(response.afterResponse == nil)
        #expect(await log.answers.isEmpty)
    }

    @Test("other payload types, other actions and clicks without a user are acknowledged and ignored", arguments: [
        SlackInboundHandlerTests.payload(type: "view_submission"), SlackInboundHandlerTests.payload(type: "shortcut"),
        SlackInboundHandlerTests.payload(action: "something_else"),
        SlackInboundHandlerTests.payload(user: ["name": "ana"]), [
            "type": "block_actions",
            "user": ["id": "U0SAMPLE1"],
            "actions": []
        ],
    ])
    func ignored(_ payload: JSONValue) async {
        let log = SlackInboundLog()
        let response = await Self.handle(Self.request(Self.form(payload)), Self.context(log))
        #expect(response.body.isEmpty)
        #expect(response.afterResponse == nil)
        #expect(await log.answers.isEmpty)
    }

    @Test("a signed url_verification body is answered with its challenge; an unsigned one is 401")
    func urlVerification() async throws {
        let body = HTTPResponseWriter.encode(["type": "url_verification", "challenge": "abc123", "token": "legacy"])
        let log = SlackInboundLog()
        let response = await Self.handle(Self.request(body), Self.context(log))
        #expect(try JSONDecoder().decode(JSONValue.self, from: response.body) == ["challenge": "abc123"])
        await Self.handle(Self.request(body, secret: "wrong"), Self.context(log), expect: 401)
        #expect(await log.answers.isEmpty)
    }

    // MARK: - Over the listener

    @Test("over the loopback listener a click is an empty 200, then resolved, and the log carries no token or user")
    func overListener() async throws {
        let log = SlackInboundLog()
        let lines = LineLog()
        let clock = ManualClock(now: Self.now)
        let channel = SlackTest.channel()
        let server = ApprovalServer(
            configuration: .init(port: 0), clock: clock, handlers: [SlackInboundHandler()],
            log: { lines.append($0) },
            contextProvider: { kind in
                kind == .slack ? await Self.context(log, channels: [channel], now: clock.now) : nil
            }
        )
        await server.start()
        guard let port = await server.state.port else {
            await withKnownIssue("loopback listener could not bind") { Issue.record("listener unavailable") }
            return
        }
        let request = Self.request(Self.form(Self.payload()))
        let reply = try await WebhookClient.send(
            port: port, path: "/approvals/slack", headers: request.headers, body: request.body
        )
        #expect(reply.status == 200)
        #expect(reply.body.isEmpty)
        try await poll("the click is resolved") { await log.answers.count == 1 }
        await server.stop()
        let text = lines.all.joined(separator: "\n")
        for leak in [Self.token, "U0SAMPLE1", "ana", SlackTest.signingSecret, "hooks.slack.com"] {
            #expect(!text.contains(leak))
        }
    }
}

extension PendingApproval {
    static func sample(
        state: State = .pending,
        decision: ApprovalDecision.Outcome? = nil,
        decidedBy: ApprovalDecision.Responder? = nil,
        decidedAt: Date? = nil
    ) -> PendingApproval {
        PendingApproval(
            runID: RunID(), executionID: ExecutionID(), flowID: FlowID(), flowVersion: 1, channelID: UUID(),
            tokenHash: ApprovalToken.hash(SlackInboundHandlerTests.token), requestedAt: SlackTest.requestedAt,
            expiresAt: SlackTest.requestedAt.addingTimeInterval(600), responders: ["U0SAMPLE1"], state: state,
            decision: decision, decidedBy: decidedBy, decidedAt: decidedAt
        )
    }
}
