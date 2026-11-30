// DiscordInboundHandlerTests — `POST /approvals/discord` (ADR 0040 §4(c), §8) with Ed25519 keys generated here (never
// real ones): PING, a valid and an invalid signature, one altered byte, a key of another channel, a non-responder, a
// replay, the type 7 body, and the whole round trip through a runtime (post, click, replay, PATCH on timeout) over a
// recording transport. Never contacts Discord; invented ids only.

import CryptoKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// What the fake coordinator was handed.
actor AnswerLog {
    private(set) var answers: [ApprovalAnswer] = []
    private var results: [ApprovalAnswerResult]

    init(_ results: [ApprovalAnswerResult]) {
        self.results = results
    }

    func next(_ answer: ApprovalAnswer) -> ApprovalAnswerResult {
        answers.append(answer)
        return results.isEmpty ? .closed(nil) : results.removeFirst()
    }
}

@Suite("Discord inbound handler")
struct DiscordInboundHandlerTests {
    static let now = Date(timeIntervalSince1970: 1_795_000_000)
    static let key = Curve25519.Signing.PrivateKey()
    static let otherKey = Curve25519.Signing.PrivateKey()
    static let responder = "80351110224678912"
    static let token = "tok_abcdefghijklmnopqrstuvwxyz0123456789ABCDE"
    static let wording = ApprovalWording(timeZone: .gmt, locale: Locale(identifier: "en_US"))

    static func channel(key: Curve25519.Signing.PrivateKey = key, channelID: String = "123456789012345678")
        -> ApprovalChannelRecord
    {
        ApprovalChannelRecord(
            slug: "family-\(channelID.suffix(3))", kind: .discord, name: "Family",
            config: [
                "bot_token": "discord_approvals", "public_key": .string(key.publicKey.rawRepresentation.hexString),
                "channel_id": .string(channelID), "responders": .array([.string(responder)]),
            ]
        )
    }

    static func signed(
        _ body: Data, key: Curve25519.Signing.PrivateKey = key, at date: Date = now
    ) throws -> ApprovalInboundRequest {
        let stamp = String(Int(date.timeIntervalSince1970))
        let signature = try key.signature(for: Data(stamp.utf8) + body)
        return ApprovalInboundRequest(
            method: "POST", path: "/approvals/discord",
            headers: [
                "X-Signature-Ed25519": signature.hexString, "X-Signature-Timestamp": stamp,
                "Content-Type": "application/json",
            ],
            body: body
        )
    }

    static func click(_ customID: String, user: String = responder, channel: String = "123456789012345678") -> Data {
        Data(#"""
        {"type":3,"channel_id":"\#(channel)","data":{"component_type":2,"custom_id":"\#(customID)"},\#
        "member":{"user":{"id":"\#(user)","username":"ana_sample","global_name":"Ana"}},"message":{"id":"1"}}
        """#.utf8)
    }

    static func context(_ channels: [ApprovalChannelRecord], log: AnswerLog) -> ApprovalInboundContext {
        ApprovalInboundContext(
            channels: channels, now: now, secrets: InMemorySecretStore(), wording: wording,
            answer: { await log.next($0) }
        )
    }

    static func json(_ response: ApprovalInboundResponse) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: response.body)
    }

    static func pending(decision: ApprovalDecision.Outcome?, state: PendingApproval.State) -> PendingApproval {
        PendingApproval(
            runID: RunID(), executionID: ExecutionID(), flowID: FlowID(), flowVersion: 1, channelID: UUID(),
            tokenHash: ApprovalToken.hash(token), requestedAt: now.addingTimeInterval(-60),
            expiresAt: now.addingTimeInterval(540), onTimeout: .denied, responders: [responder],
            renderedTitle: "Was that you?", renderedBody: "It came on.",
            labels: .init(approve: "Approve", deny: "Deny"), state: state, decision: decision,
            decidedBy: decision == nil ? nil : ApprovalDecision.Responder(
                channel: "discord",
                id: responder,
                name: "Ana"
            ),
            decidedAt: decision == nil ? nil : now
        )
    }

    @Test("PING → 200 {\"type\":1}")
    func ping() async throws {
        let log = AnswerLog([])
        let response = try await DiscordInboundHandler().handle(
            Self.signed(Data(#"{"type":1,"id":"1"}"#.utf8)), context: Self.context([Self.channel()], log: log)
        )
        #expect(response.status == 200)
        #expect(try Self.json(response) == ["type": 1])
        #expect(await log.answers.isEmpty)
    }

    @Test("401: no headers, another key, one altered byte, a stale timestamp; nothing reaches the coordinator")
    func badSignatures() async throws {
        let log = AnswerLog([])
        let context = Self.context([Self.channel()], log: log)
        let handler = DiscordInboundHandler()
        let body = Self.click("approve:\(Self.token)")

        let unsigned = ApprovalInboundRequest(method: "POST", path: "/approvals/discord", headers: [:], body: body)
        #expect(await handler.handle(unsigned, context: context).status == 401)
        #expect(try await handler.handle(Self.signed(body, key: Self.otherKey), context: context).status == 401)
        var altered = try Self.signed(body)
        altered.body[altered.body.startIndex + 10] ^= 0x01
        #expect(await handler.handle(altered, context: context).status == 401)
        let stale = try Self.signed(body, at: Self.now.addingTimeInterval(-301))
        #expect(await handler.handle(stale, context: context).status == 401)
        let alteredPing = try Self.signed(Data(#"{"type":1}"#.utf8))
        var tampered = alteredPing
        tampered.body = Data(#"{"type":2}"#.utf8)
        #expect(await handler.handle(tampered, context: context).status == 401)
        #expect(await log.answers.isEmpty)
    }

    @Test("accepted click → type 7 with the outcome line and no components; the answer names the verifying channel")
    func acceptedIsUpdateMessage() async throws {
        let first = Self.channel(key: Self.otherKey, channelID: "111111111111111111")
        let second = Self.channel()
        let log = AnswerLog([.accepted(Self.pending(decision: .approved, state: .answered))])
        let response = try await DiscordInboundHandler().handle(
            Self.signed(Self.click("approve:\(Self.token)")), context: Self.context([first, second], log: log)
        )
        #expect(response.status == 200)
        let json = try Self.json(response)
        #expect(json["type"] == 7)
        #expect(json["data"]?["components"] == [])
        let expected = "**Was that you?**\nIt came on.\n-# Approved by Ana at " + Self.wording.time(Self.now)
        #expect(json["data"]?["content"]?.stringValue == expected)
        #expect(json["data"]?["allowed_mentions"] == ["parse": []])
        let answer = try #require(await log.answers.first)
        #expect(answer.token == Self.token)
        #expect(answer.decision == .approved)
        #expect(answer.channelID == second.id)
        #expect(answer.updatesMessageInResponse)
        #expect(answer.responder == ApprovalDecision.Responder(channel: "discord", id: Self.responder, name: "Ana"))
    }

    @Test("a deny click from a DM-shaped payload (user, not member) reads the id and username")
    func denyFromUser() async throws {
        let log = AnswerLog([.accepted(Self.pending(decision: .denied, state: .answered))])
        let user = #"{"id":"\#(Self.responder)","username":"ana_sample"}"#
        let body = Data(#"{"type":3,"data":{"custom_id":"deny:\#(Self.token)"},"user":\#(user)}"#.utf8)
        let response = try await DiscordInboundHandler().handle(
            Self.signed(body), context: Self.context([Self.channel()], log: log)
        )
        let content = try Self.json(response)["data"]?["content"]?.stringValue
        #expect(content?.hasSuffix("-# Denied by Ana at " + Self.wording.time(Self.now)) == true)
        let answer = try #require(await log.answers.first)
        #expect(answer.decision == .denied)
        #expect(answer.responder.name == "ana_sample")
    }

    @Test("non-responder → ephemeral type 4 flag 64 naming who may answer; the message stays")
    func refused() async throws {
        let log = AnswerLog([.refused(allowed: [Self.responder])])
        let response = try await DiscordInboundHandler().handle(
            Self.signed(Self.click("approve:\(Self.token)", user: "99999999999999999")),
            context: Self.context([Self.channel()], log: log)
        )
        let json = try Self.json(response)
        #expect(json["type"] == 4)
        #expect(json["data"]?["flags"] == 64)
        #expect(json["data"]?["content"] == .string("Only <@\(Self.responder)> can answer this."))
        #expect(json["data"]?["components"] == nil)
    }

    @Test("replay of an answered click → ephemeral \"Already answered …\"; unknown token → \"no longer open\"")
    func replay() async throws {
        let log = AnswerLog([.closed(Self.pending(decision: .approved, state: .answered)), .closed(nil)])
        let context = Self.context([Self.channel()], log: log)
        let request = try Self.signed(Self.click("approve:\(Self.token)"))
        let first = try await Self.json(DiscordInboundHandler().handle(request, context: context))
        #expect(first["type"] == 4)
        #expect(first["data"]?["flags"] == 64)
        let expected = "Already answered by Ana at " + Self.wording.time(Self.now) + "."
        #expect(first["data"]?["content"]?.stringValue == expected)
        let second = try await Self.json(DiscordInboundHandler().handle(request, context: context))
        #expect(second["data"]?["content"] == "This question is no longer open.")
    }

    @Test("400 for a signed body that is not a click Sereno sent")
    func badRequests() async throws {
        let log = AnswerLog([])
        let context = Self.context([Self.channel()], log: log)
        for body in [
            "not json",
            #"{"type":2}"#,
            #"{"type":3,"data":{"custom_id":"other:x"},"user":{"id":"1"}}"#,
            #"{"type":3,"data":{"custom_id":"approve:x"}}"#,
        ] {
            #expect(try await DiscordInboundHandler().handle(Self.signed(Data(body.utf8)), context: context)
                .status == 400)
        }
        #expect(await log.answers.isEmpty)
    }
}

// MARK: - Round trip through the runtime

@Suite("Discord approval round trip")
struct DiscordRoundTripTests {
    static let channelID = "123456789012345678"
    static let messageID = "223456789012345678"
    static let postURL = "https://discord.com/api/v10/channels/\(channelID)/messages"
    static let patchURL = "https://discord.com/api/v10/channels/\(channelID)/messages/\(messageID)"
    static let responder = "80351110224678912"

    struct Rig {
        let runtime: AppRuntime
        let clock: ManualClock
        let transport: ScriptedTransport
        let key = Curve25519.Signing.PrivateKey()

        init() async {
            clock = ManualClock(now: ApprovalHarness.t0)
            let ok = { (json: String) in
                ScriptedTransport.Answer.response(HTTPTransportResponse(
                    status: 200, headers: [:], body: Data(json.utf8), duration: 0
                ))
            }
            transport = ScriptedTransport([
                .init(method: "POST", url: DiscordRoundTripTests.postURL):
                    ok(#"{"id":"\#(DiscordRoundTripTests.messageID)"}"#),
                .init(method: "PATCH", url: DiscordRoundTripTests.patchURL): ok("{}"),
            ])
            let secrets = InMemorySecretStore()
            await secrets.setSecret("test-bot-token-not-real", named: "discord_approvals")
            runtime = AppRuntime(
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
        }

        func start(timeout: JSONValue) async throws -> Flow {
            await runtime.start()
            try await runtime.saveApprovalChannel(ApprovalChannelRecord(
                slug: "family", kind: .discord, name: "Family",
                config: [
                    "bot_token": "discord_approvals",
                    "public_key": .string(key.publicKey.rawRepresentation.hexString),
                    "channel_id": .string(DiscordRoundTripTests.channelID),
                    "responders": .array([.string(DiscordRoundTripTests.responder)]),
                ]
            ))
            let repository = try #require(await runtime.flowRepository)
            let flow = try await repository.save(
                ApprovalHarness.flow(channel: "family", timeout: timeout), at: clock.now
            )
            await runtime.apply(flow: flow)
            return flow
        }

        func status(_ id: RunID) async throws -> RunStatus? {
            try await #require(await runtime.runRepository).run(id: id)?.status
        }

        func wait(_ id: RunID, _ status: RunStatus) async throws {
            try await poll("run \(status.rawValue)") { try await self.status(id) == status }
        }

        /// The token in the Approve button of the last posted message.
        func postedToken() async throws -> String {
            let post = try #require(await transport.requests.last { $0.httpMethod == "POST" })
            let body = try JSONDecoder().decode(JSONValue.self, from: #require(post.httpBody))
            let customID = try #require(body["components"]?[0]?["components"]?[0]?["custom_id"]?.stringValue)
            return String(customID.dropFirst("approve:".count))
        }

        func click(_ customID: String, user: String = DiscordRoundTripTests.responder) async throws
            -> ApprovalInboundResponse
        {
            let context = try #require(await runtime.approvalContext(.discord))
            let body = DiscordInboundHandlerTests.click(customID, user: user, channel: DiscordRoundTripTests.channelID)
            let stamp = String(Int(context.now.timeIntervalSince1970))
            let signature = try key.signature(for: Data(stamp.utf8) + body)
            let request = ApprovalInboundRequest(
                method: "POST", path: "/approvals/discord",
                headers: ["X-Signature-Ed25519": signature.hexString, "X-Signature-Timestamp": stamp], body: body
            )
            return await DiscordInboundHandler().handle(request, context: context)
        }
    }

    @Test("post → non-responder refused → approve answered with type 7 (no PATCH) → replay already answered")
    func answered() async throws {
        let rig = await Rig()
        let flow = try await rig.start(timeout: "10m")
        let id = try await rig.runtime.runFlow(flowID: flow.id)
        try await rig.wait(id, .waiting)
        let token = try await rig.postedToken()

        let refused = try await DiscordInboundHandlerTests.json(rig.click(
            "approve:\(token)",
            user: "99999999999999999"
        ))
        #expect(refused["type"] == 4)
        #expect(try await rig.status(id) == .waiting)

        let accepted = try await DiscordInboundHandlerTests.json(rig.click("approve:\(token)"))
        #expect(accepted["type"] == 7)
        #expect(accepted["data"]?["components"] == [])
        #expect(accepted["data"]?["content"]?.stringValue?.contains("-# Approved by Ana at ") == true)
        try await rig.wait(id, .succeeded)

        let replay = try await DiscordInboundHandlerTests.json(rig.click("deny:\(token)"))
        #expect(replay["type"] == 4)
        #expect(replay["data"]?["content"]?.stringValue?.hasPrefix("Already answered by Ana at ") == true)
        #expect(await rig.transport.requests.allSatisfy { $0.httpMethod == "POST" })
        await rig.runtime.stop()
    }

    @Test("no answer: at expires_at the message is PATCHed with the timeout line and no buttons")
    func timeout() async throws {
        let rig = await Rig()
        let flow = try await rig.start(timeout: "30s")
        let id = try await rig.runtime.runFlow(flowID: flow.id)
        try await rig.wait(id, .waiting)
        let deadline = ApprovalHarness.t0.addingTimeInterval(30)
        await waitForSleeper(on: rig.clock, deadline: deadline)
        await rig.clock.advance(to: deadline)
        try await rig.wait(id, .succeeded)
        try await poll("PATCH") { await rig.transport.requests.contains { $0.httpMethod == "PATCH" } }
        let patch = try #require(await rig.transport.requests.last { $0.httpMethod == "PATCH" })
        #expect(patch.url?.absoluteString == DiscordRoundTripTests.patchURL)
        let body = try JSONDecoder().decode(JSONValue.self, from: #require(patch.httpBody))
        #expect(body["components"] == [])
        #expect(body["content"]?.stringValue?.hasSuffix("-# No answer in 30 seconds · treated as denied") == true)
        await rig.runtime.stop()
    }
}
