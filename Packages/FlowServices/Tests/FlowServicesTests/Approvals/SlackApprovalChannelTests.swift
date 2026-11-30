// SlackApprovalChannelTests — the Slack channel's outbound calls over a scripted transport (ADR 0040 §4(b), D-148):
// the chat.postMessage body, chat.update on each outcome with the buttons gone, the ephemeral reply through
// response_url, and errors that never carry the bot token or the question's token. Nothing contacts Slack; every
// name, id and token is invented.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

enum SlackTest {
    static let botToken = "xoxb-0000-test-bot-token-sample"
    static let signingSecret = "0123456789abcdef-test-signing-secret"
    static let postURL = "https://slack.com/api/chat.postMessage"
    static let updateURL = "https://slack.com/api/chat.update"
    static let responseURL = "https://hooks.slack.com/actions/T0SAMPLE/1234/abcdef"
    static let requestedAt = Date(timeIntervalSince1970: 1_795_000_000)
    static let wording = ApprovalWording(
        timeZone: TimeZone(identifier: "UTC") ?? .current,
        locale: Locale(identifier: "en_US")
    )

    static func channel(
        id: UUID = UUID(),
        config: [String: JSONValue] = [:]
    ) -> ApprovalChannelRecord {
        var base: [String: JSONValue] = [
            "channel_id": "C0SAMPLE", "bot_token": "slack_approvals", "signing_secret": "slack_approvals_signing",
            "responders": ["U0SAMPLE1"],
        ]
        base.merge(config) { $1 }
        return ApprovalChannelRecord(
            id: id,
            slug: "home-alerts",
            kind: .slack,
            name: "Home alerts",
            config: .object(base)
        )
    }

    static func question(
        token: String = ApprovalToken.generate(),
        title: String? = "Was that you?",
        body: String? = "Porch light just came on.",
        labels: PendingApproval.Labels = PendingApproval.Labels(approve: "Approve", deny: "Deny"),
        channel: ApprovalChannelRecord = channel()
    ) -> ApprovalQuestion {
        ApprovalQuestion(
            approvalID: UUID(), token: token, title: title, body: body, labels: labels, flowName: "Porch light",
            channel: channel, requestedAt: requestedAt, expiresAt: requestedAt.addingTimeInterval(600),
            onTimeout: .denied, responders: ["U0SAMPLE1"]
        )
    }

    static func message(reference: JSONValue? = ["channel": "C0SAMPLE", "ts": "1795000000.000100"]) -> ApprovalMessage {
        ApprovalMessage(
            approvalID: UUID(), messageRef: reference, title: "Was that you?", body: "Porch light just came on.",
            labels: PendingApproval.Labels(approve: "Approve", deny: "Deny"), flowName: "Porch light",
            channel: channel(), requestedAt: requestedAt, expiresAt: requestedAt.addingTimeInterval(600)
        )
    }

    static func ok(_ json: JSONValue) -> ScriptedTransport.Answer {
        .response(HTTPTransportResponse(status: 200, headers: [:], body: HTTPResponseWriter.encode(json), duration: 0))
    }

    static func secrets(_ values: [String: String] = ["slack_approvals": botToken]) -> InMemorySecretStore {
        InMemorySecretStore(values)
    }

    static func body(_ request: URLRequest) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: #require(request.httpBody))
    }
}

@Suite("Slack approval channel (ADR 0040 §4(b), D-148)")
struct SlackApprovalChannelTests {
    private func makeChannel(
        _ answers: [ScriptedTransport.Key: ScriptedTransport.Answer] = [:],
        secrets: InMemorySecretStore = SlackTest.secrets()
    ) -> (SlackApprovalChannel, ScriptedTransport) {
        let transport = ScriptedTransport(answers)
        return (SlackApprovalChannel(transport: transport, secrets: secrets, wording: SlackTest.wording), transport)
    }

    private static let postKey = ScriptedTransport.Key(method: "POST", url: SlackTest.postURL)
    private static let updateKey = ScriptedTransport.Key(method: "POST", url: SlackTest.updateURL)

    @Test("post sends chat.postMessage with the bot token, bold title, body, footer and two token buttons")
    func postShape() async throws {
        let (channel, transport) = makeChannel([
            Self.postKey: SlackTest.ok(["ok": true, "channel": "C0SAMPLE", "ts": "1795000000.000100"]),
        ])
        let question = SlackTest.question()
        let reference = try await channel.post(question)
        #expect(reference == ["channel": "C0SAMPLE", "ts": "1795000000.000100"])

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(SlackTest.botToken)")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json; charset=utf-8")
        let body = try SlackTest.body(request)
        #expect(body["channel"] == "C0SAMPLE")
        #expect(body["text"] == "Was that you?")
        let blocks = try #require(body["blocks"]?.arrayValue)
        #expect(blocks.count == 4)
        #expect(blocks[0] == ["type": "section", "text": ["type": "mrkdwn", "text": "*Was that you?*"]])
        #expect(blocks[1]["text"]?["text"] == "Porch light just came on.")
        #expect(blocks[2]["type"] == "context")
        #expect(blocks[2]["elements"]?[0]?["text"] == "Sereno · Porch light · answer within 10 minutes")
        let buttons = try #require(blocks[3]["elements"]?.arrayValue)
        #expect(blocks[3]["type"] == "actions")
        #expect(buttons.map { $0["action_id"] } == ["approve", "deny"])
        #expect(buttons.map { $0["style"] } == ["primary", "danger"])
        #expect(buttons.map { $0["value"]?.stringValue } == [question.token, question.token])
        #expect(buttons.map { $0["text"]?["text"] } == ["Approve", "Deny"])
        // Nothing but the rendered words, the Flow name and the token leaves the Mac.
        let data = try #require(request.httpBody)
        let text = try #require(String(bytes: data, encoding: .utf8))
        for secret in ["slack_approvals", question.approvalID.uuidString, "home-alerts"] {
            #expect(!text.contains(secret))
        }
    }

    @Test("rendered text is escaped, custom labels are used, and a blank title falls back to the Flow name")
    func escapingAndLabels() async throws {
        let (channel, transport) = makeChannel([Self.postKey: SlackTest.ok(["ok": true, "ts": "1.2"])])
        let question = SlackTest.question(
            title: "  ", body: "Door <!channel> & <https://example.invalid|click>",
            labels: PendingApproval.Labels(approve: "Open it", deny: "Keep shut")
        )
        let reference = try await channel.post(question)
        #expect(reference == ["channel": "C0SAMPLE", "ts": "1.2"])
        let body = try SlackTest.body(#require(await transport.requests.first))
        let blocks = try #require(body["blocks"]?.arrayValue)
        #expect(blocks[0]["text"]?["text"] == "Door &lt;!channel&gt; &amp; &lt;https://example.invalid|click&gt;")
        #expect(body["text"] == "Porch light")
        #expect(blocks.last?["elements"]?.arrayValue?.map { $0["text"]?["text"] } == ["Open it", "Keep shut"])
    }

    @Test("post failures map to channel errors with no token, secret or response body in them")
    func postErrors() async throws {
        let question = SlackTest.question()
        let cases: [(answer: ScriptedTransport.Answer?, expected: String)] = [
            (SlackTest.ok(["ok": false, "error": "channel_not_found"]), "channel_not_found"),
            (
                SlackTest.ok(["ok": false, "error": .string("Weird <\(SlackTest.botToken)>")]),
                "unknown error"
            ),
            (.failure(.timeout), "did not answer"),
            (.failure(.connection("refused xoxb")), "could not be reached"),
            (
                .response(.init(status: 500, headers: [:], body: Data("xoxb boom".utf8), duration: 0)),
                "HTTP 500"
            ),
            (.response(.init(status: 429, headers: [:], body: Data(), duration: 0)), "limiting"),
            (
                .response(.init(status: 200, headers: [:], body: Data("<html>".utf8), duration: 0)),
                "not readable"
            ),
            (SlackTest.ok(["ok": true]), "did not say where"),
            (nil, "not in Credentials"),
        ]
        for (answer, expected) in cases {
            // No scripted answer: the bot token is missing, so nothing is sent.
            let secrets = answer == nil ? SlackTest.secrets([:]) : SlackTest.secrets()
            let (channel, transport) = makeChannel(answer.map { [Self.postKey: $0] } ?? [:], secrets: secrets)
            do {
                _ = try await channel.post(question)
                Issue.record("expected a failure for \(expected)")
            } catch let error as ApprovalChannelError {
                #expect(error.message.contains(expected), "\(error.message)")
                for leak in [SlackTest.botToken, "xoxb", question.token, "boom", "<html>"] {
                    #expect(!error.description.contains(leak))
                }
            }
            if answer == nil {
                #expect(await transport.requests.isEmpty)
            }
        }
    }

    @Test("a channel without a channel ID fails before any request")
    func missingChannelID() async throws {
        let (channel, transport) = makeChannel()
        let question = SlackTest.question(channel: SlackTest.channel(config: ["channel_id": "  "]))
        await #expect(throws: ApprovalChannelError.self) { try await channel.post(question) }
        #expect(await transport.requests.isEmpty)
    }

    @Test("the bot token is read by the credential name in the config")
    func credentialByName() async throws {
        let (channel, transport) = makeChannel(
            [Self.postKey: SlackTest.ok(["ok": true, "ts": "1.2"])],
            secrets: SlackTest.secrets(["other_bot": "xoxb-other-sample"])
        )
        _ = try await channel.post(SlackTest.question(channel: SlackTest.channel(config: ["bot_token": "other_bot"])))
        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer xoxb-other-sample")
    }

    @Test("update replaces the message with chat.update: same words, the outcome as last line, no buttons", arguments: [
        (ApprovalMessageOutcome.approved(
            by: .init(channel: "slack", id: "U0SAMPLE1", name: "ana"), at: SlackTest.requestedAt.addingTimeInterval(120)
        ), "Approved by ana at " + SlackTest.wording.time(SlackTest.requestedAt.addingTimeInterval(120))),
        (
            .denied(by: .init(channel: "slack", id: "U0SAMPLE1", name: nil), at: SlackTest.requestedAt),
            "Denied by <@U0SAMPLE1> at " + SlackTest.wording.time(SlackTest.requestedAt)
        ),
        (.timedOut(onTimeout: .denied), "No answer in 10 minutes · treated as denied"),
        (.timedOut(onTimeout: .approved), "No answer in 10 minutes · treated as approved"),
        (.cancelled(.cancelled), "Cancelled in Sereno"),
    ])
    func update(outcome: ApprovalMessageOutcome, footer: String) async throws {
        let (channel, transport) = makeChannel([Self.updateKey: SlackTest.ok(["ok": true])])
        try await channel.update(SlackTest.message(), outcome: outcome)
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString == SlackTest.updateURL)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(SlackTest.botToken)")
        let body = try SlackTest.body(request)
        #expect(body["channel"] == "C0SAMPLE")
        #expect(body["ts"] == "1795000000.000100")
        let blocks = try #require(body["blocks"]?.arrayValue)
        #expect(blocks.map { $0["type"] } == ["section", "section", "context"])
        #expect(blocks[0]["text"]?["text"] == "*Was that you?*")
        #expect(blocks[2]["elements"]?[0]?["text"]?.stringValue == footer)
    }

    @Test("update without a message reference sends nothing; a refused update throws")
    func updateEdges() async throws {
        let (channel, transport) = makeChannel([Self.updateKey: SlackTest.ok([
            "ok": false,
            "error": "message_not_found",
        ])])
        try await channel.update(SlackTest.message(reference: nil), outcome: .cancelled(.cancelled))
        #expect(await transport.requests.isEmpty)
        await #expect(throws: ApprovalChannelError.self) {
            try await channel.update(SlackTest.message(), outcome: .cancelled(.cancelled))
        }
    }

    @Test("an ephemeral reply goes to response_url only, unauthenticated, as response_type ephemeral")
    func ephemeral() async throws {
        let key = ScriptedTransport.Key(method: "POST", url: SlackTest.responseURL)
        let (channel, transport) = makeChannel([
            key: .response(.init(status: 200, headers: [:], body: Data("ok".utf8), duration: 0)),
        ])
        try await channel.replyEphemerally(
            ApprovalWording.notAResponder(allowed: ["U0SAMPLE1", "U0SAMPLE2"]), replyRef: .string(SlackTest.responseURL)
        )
        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try SlackTest.body(request)
        #expect(body == [
            "response_type": "ephemeral", "replace_original": false,
            "text": "Only <@U0SAMPLE1> or <@U0SAMPLE2> can answer this.",
        ])
    }

    @Test("a reply address that is not Slack's hooks host is refused without a request", arguments: [
        JSONValue.string("http://hooks.slack.com/actions/x"), .string("https://example.invalid/hook"),
        .string("https://hooks.slack.com.example.invalid/x"), .string("not a url"), .number(1), .null,
    ])
    func ephemeralRefusesOtherHosts(_ replyRef: JSONValue) async throws {
        let (channel, transport) = makeChannel()
        await #expect(throws: ApprovalChannelError.self) {
            try await channel.replyEphemerally(ApprovalEphemeralReply(text: "x"), replyRef: replyRef)
        }
        #expect(await transport.requests.isEmpty)
    }

    @Test("the registry ships the Slack channel and handler")
    func registry() {
        let dependencies = ApprovalChannelDependencies(
            transport: ScriptedTransport(), secrets: InMemorySecretStore(),
            clock: ManualClock(now: SlackTest.requestedAt)
        )
        #expect(ApprovalChannelRegistry.channels(dependencies).map(\.kind).contains(.slack))
        #expect(ApprovalChannelRegistry.handlers(dependencies).map(\.kind).contains(.slack))
    }
}
