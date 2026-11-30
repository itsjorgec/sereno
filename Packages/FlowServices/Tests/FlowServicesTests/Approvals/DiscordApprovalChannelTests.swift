// DiscordApprovalChannelTests — the Discord channel over a recording transport (ADR 0040 §4(c), D-148): the post's
// URL, bot header and body shape, the message_ref, the PATCH that removes the buttons, and refusals that never carry
// the token or the vendor's body. Never contacts Discord; invented ids only.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Discord approval channel")
struct DiscordApprovalChannelTests {
    static let channelID = "123456789012345678"
    static let messageID = "223456789012345678"
    static let botToken = "test-bot-token-not-real"
    static let t0 = Date(timeIntervalSince1970: 1_795_000_000)
    static let postURL = "https://discord.com/api/v10/channels/\(channelID)/messages"
    static let patchURL = "https://discord.com/api/v10/channels/\(channelID)/messages/\(messageID)"

    static func record(config: JSONValue? = nil) -> ApprovalChannelRecord {
        ApprovalChannelRecord(
            slug: "family", kind: .discord, name: "Family",
            config: config ?? [
                "bot_token": "discord_approvals", "public_key": "00", "channel_id": .string(channelID),
                "responders": ["80351110224678912"],
            ]
        )
    }

    static func question(token: String = "tok_abcdefghijklmnopqrstuvwxyz0123456789ABCDE", body: String? = "It came on.")
        -> ApprovalQuestion
    {
        ApprovalQuestion(
            approvalID: UUID(), token: token, title: "Was that you?", body: body,
            labels: .init(approve: "Approve", deny: "Deny"), flowName: "Porch light", channel: record(),
            requestedAt: t0, expiresAt: t0.addingTimeInterval(600), onTimeout: .denied,
            responders: ["80351110224678912"]
        )
    }

    static func ok(_ json: String = "{}") -> ScriptedTransport.Answer {
        .response(HTTPTransportResponse(status: 200, headers: [:], body: Data(json.utf8), duration: 0))
    }

    static func make(_ answers: [ScriptedTransport.Key: ScriptedTransport.Answer]) async
        -> (DiscordApprovalChannel, ScriptedTransport)
    {
        let transport = ScriptedTransport(answers)
        let secrets = InMemorySecretStore()
        await secrets.setSecret(botToken, named: "discord_approvals")
        let wording = ApprovalWording(timeZone: .gmt, locale: Locale(identifier: "en_US"))
        return (DiscordApprovalChannel(transport: transport, secrets: secrets, wording: wording), transport)
    }

    static func body(_ request: URLRequest) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: #require(request.httpBody))
    }

    @Test("post: bot header, content with bold title and small last line, two buttons carrying the token")
    func post() async throws {
        let (channel, transport) = await Self.make([
            .init(method: "POST", url: Self.postURL): Self.ok(#"{"id":"\#(Self.messageID)","channel_id":"x"}"#),
        ])
        let question = Self.question()
        let reference = try await channel.post(question)
        #expect(reference == ["channel_id": .string(Self.channelID), "message_id": .string(Self.messageID)])
        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot \(Self.botToken)")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try Self.body(request)
        #expect(body["content"] == "**Was that you?**\nIt came on.\n-# Sereno · Porch light · answer within 10 minutes")
        #expect(body["allowed_mentions"] == ["parse": []])
        let row = try #require(body["components"]?[0])
        #expect(row["type"] == 1)
        let buttons = try #require(row["components"]?.arrayValue)
        #expect(buttons.count == 2)
        #expect(buttons[0]["custom_id"] == .string("approve:\(question.token)"))
        #expect(buttons[0]["style"] == 3)
        #expect(buttons[0]["label"] == "Approve")
        #expect(buttons[1]["custom_id"] == .string("deny:\(question.token)"))
        #expect(buttons[1]["style"] == 4)
        #expect((buttons[0]["custom_id"]?.stringValue?.count ?? 0) <= 100)
    }

    @Test("update on timeout: PATCH with the outcome line and no buttons")
    func patchOnTimeout() async throws {
        let (channel, transport) = await Self.make([.init(method: "PATCH", url: Self.patchURL): Self.ok()])
        let message = ApprovalMessage(
            approvalID: UUID(),
            messageRef: ["channel_id": .string(Self.channelID), "message_id": .string(Self.messageID)],
            title: "Was that you?", body: nil, labels: .init(approve: "Approve", deny: "Deny"),
            flowName: "Porch light", channel: Self.record(), requestedAt: Self.t0,
            expiresAt: Self.t0.addingTimeInterval(600)
        )
        try await channel.update(message, outcome: .timedOut(onTimeout: .denied))
        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "PATCH")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot \(Self.botToken)")
        let body = try Self.body(request)
        #expect(body["content"] == "**Was that you?**\n-# No answer in 10 minutes · treated as denied")
        #expect(body["components"] == [])

        try await channel.update(message, outcome: .cancelled(.cancelled))
        let second = try Self.body(#require(await transport.requests.last))
        #expect(second["content"] == "**Was that you?**\n-# Cancelled in Sereno")
    }

    @Test("refusals: a missing token, a bad channel id, a vendor error; no token or body in the message")
    func refusals() async throws {
        let (channel, transport) = await Self.make([
            .init(method: "POST", url: Self.postURL): .response(HTTPTransportResponse(
                status: 403, headers: [:], body: Data(#"{"message":"Missing Access secret-ish"}"#.utf8), duration: 0
            )),
        ])
        let question = Self.question()
        let error = await #expect(throws: ApprovalChannelError.self) { try await channel.post(question) }
        #expect(error?.message.contains("permissions") == true)
        #expect(error?.message.contains("secret-ish") == false)
        #expect(error?.message.contains(question.token) == false)
        #expect(error?.message.contains(Self.botToken) == false)

        var bad = question
        bad.channel = Self.record(config: ["channel_id": "../../users/@me", "bot_token": "discord_approvals"])
        await #expect(throws: ApprovalChannelError.self) { try await channel.post(bad) }

        var noToken = question
        noToken.channel = Self.record(config: ["channel_id": .string(Self.channelID), "bot_token": "absent"])
        let missing = await #expect(throws: ApprovalChannelError.self) { try await channel.post(noToken) }
        #expect(missing?.message == "The Discord bot token is not in Credentials.")
        #expect(await transport.requests.count == 1) // only the first post reached the transport
    }

    @Test("content over 2,000 characters cuts the body and keeps the last line")
    func truncation() {
        let text = DiscordMessage.content(
            title: "Title", body: String(repeating: "x", count: 3000), footer: "Sereno · F · answer within 1 day"
        )
        #expect(text.count == 2000)
        #expect(text.hasSuffix("…\n-# Sereno · F · answer within 1 day"))
        #expect(DiscordMessage.content(title: " ", body: nil, footer: "f") == "-# f")
    }
}
