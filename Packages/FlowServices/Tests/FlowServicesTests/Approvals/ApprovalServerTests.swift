// ApprovalServerTests — the approvals listener on a real loopback socket, port 0 (ADR 0040 test plan): 404 on unknown
// paths and disabled kinds, 401 on bad signatures, Slack's empty 200 before processing, Discord's PING → PONG, the
// overall and health rate limits, the body cap, the reachability nonce round trip, and log lines with no token or
// nonce.

import CryptoKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// What the test handlers saw after their responses were sent.
actor ProcessedLog {
    private(set) var items: [String] = []

    func append(_ item: String) {
        items.append(item)
    }
}

/// A Slack-shaped handler over `SlackSignature`: 401 unless signed, else an empty 200 and the work after it.
struct TestSlackHandler: ApprovalInboundHandler {
    let kind = ApprovalChannelRecord.Kind.slack
    let processed: ProcessedLog

    func handle(_ request: ApprovalInboundRequest, context: ApprovalInboundContext) async -> ApprovalInboundResponse {
        guard let channel = context.channels.first,
              let name = channel.config["signing_secret"]?.stringValue,
              let secret = try? await context.secrets.secret(named: name),
              case .success = SlackSignature.verify(
                  signature: request.header("X-Slack-Signature"),
                  timestamp: request.header("X-Slack-Request-Timestamp"),
                  body: request.body, secret: secret, now: context.now
              )
        else { return .unauthorized }
        let processed = processed
        return ApprovalInboundResponse(status: 200) { await processed.append("slack") }
    }
}

/// A Discord-shaped handler over `DiscordSignature`: 401 unless signed; `type: 1` → `{ "type": 1 }`.
struct TestDiscordHandler: ApprovalInboundHandler {
    let kind = ApprovalChannelRecord.Kind.discord

    func handle(_ request: ApprovalInboundRequest, context: ApprovalInboundContext) async -> ApprovalInboundResponse {
        guard let key = context.channels.first?.config["public_key"]?.stringValue,
              case .success = DiscordSignature.verify(
                  signature: request.header("X-Signature-Ed25519"),
                  timestamp: request.header("X-Signature-Timestamp"),
                  body: request.body, publicKey: key, now: context.now
              )
        else { return .unauthorized }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: request.body), json["type"] == 1 else {
            return .badRequest
        }
        return ApprovalInboundResponse(status: 200, json: ["type": 1])
    }
}

/// Sends every request to the loopback listener instead of the public host (the tunnel, in a test).
struct LoopbackTransport: HTTPTransport {
    let port: UInt16

    func perform(_ request: URLRequest, options _: HTTPTransportOptions) async throws -> HTTPTransportResponse {
        guard let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw HTTPTransportError.connection("no url")
        }
        parts.scheme = "http"
        parts.host = "127.0.0.1"
        parts.port = Int(port)
        let result = try await WebhookClient.send(
            "GET", port: port, path: (parts.path) + (parts.query.map { "?" + $0 } ?? "")
        )
        return HTTPTransportResponse(status: result.status, headers: [:], body: result.body, duration: 0)
    }
}

struct ApprovalServerHarness {
    static let now = Date(timeIntervalSince1970: 1_795_000_000)
    static let signingSecret = "test-signing-secret"
    static let discordKey = Curve25519.Signing.PrivateKey()

    let server: ApprovalServer
    let clock = ManualClock(now: ApprovalServerHarness.now)
    let lines = LineLog()
    let processed = ProcessedLog()

    init(configuration: ApprovalServerConfiguration = .init(port: 0), enabled: Set<ApprovalChannelRecord.Kind>) {
        let lines = lines
        let clock = clock
        let secrets = InMemorySecretStore(["slack_signing": Self.signingSecret])
        let channels = [
            ApprovalChannelRecord(slug: "slack-home", kind: .slack, name: "Home", config: [
                "signing_secret": "slack_signing",
            ]),
            ApprovalChannelRecord(slug: "discord-home", kind: .discord, name: "Family", config: [
                "public_key": .string(Self.discordKey.publicKey.rawRepresentation.hexString),
            ]),
        ]
        server = ApprovalServer(
            configuration: configuration, clock: clock,
            handlers: [TestSlackHandler(processed: processed), TestDiscordHandler()],
            log: { lines.append($0) },
            contextProvider: { kind in
                guard enabled.contains(kind) else { return nil }
                return await ApprovalInboundContext(
                    channels: channels.filter { $0.kind == kind }, now: clock.now, secrets: secrets,
                    answer: { _ in .closed(nil) }
                )
            }
        )
    }

    func start() async -> UInt16? {
        await server.start()
        if let port = await server.state.port {
            return port
        }
        await withKnownIssue("loopback listener could not bind") { Issue.record("listener unavailable") }
        return nil
    }

    static func slackHeaders(body: Data, secret: String = signingSecret) -> [String: String] {
        let stamp = String(Int(now.timeIntervalSince1970))
        return [
            "Content-Type": "application/x-www-form-urlencoded",
            "X-Slack-Request-Timestamp": stamp,
            "X-Slack-Signature": SlackSignature.signature(secret: secret, timestamp: stamp, body: body),
        ]
    }
}

@Suite("Approvals listener over loopback (ADR 0040 §5, §6)", .timeLimit(.minutes(1)))
struct ApprovalServerTests {
    @Test("the defaults are 127.0.0.1:8645, 120 requests a minute, 10 on health, the webhook's caps")
    func defaults() {
        let configuration = ApprovalServerConfiguration()
        #expect(configuration.port == 8645)
        #expect(configuration.requestsPerMinute == 120)
        #expect(configuration.healthRequestsPerMinute == 10)
        #expect(configuration.maxBodyBytes == 1 << 20)
        #expect(configuration.maxHeaderBytes == 16 << 10)
        #expect(configuration.maxConnections == 32)
    }

    @Test("404 on unknown paths, wrong methods, disabled kinds and kinds with no handler")
    func notFound() async throws {
        let harness = ApprovalServerHarness(enabled: [.slack])
        guard let port = await harness.start() else { return }
        #expect(try await WebhookClient.send("GET", port: port, path: "/").status == 404)
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy").status == 404)
        #expect(try await WebhookClient.send(port: port, path: "/approvals/slack/extra").status == 404)
        #expect(try await WebhookClient.send("GET", port: port, path: "/approvals/slack").status == 404)
        #expect(try await WebhookClient.send(port: port, path: "/approvals/discord", body: Data("{}".utf8)).status
            == 404)
        #expect(try await WebhookClient.send(port: port, path: "/approvals/teams", body: Data("{}".utf8)).status == 404)
        #expect(try await WebhookClient.send(port: port, path: "/approvals/health").status == 404)
        try await poll("the refused log line") { harness.lines.all.contains("approvals: refused 404") }
        await harness.server.stop()
    }

    @Test("Slack: unsigned or wrongly signed is 401; signed is an empty 200 and the work runs after it")
    func slack() async throws {
        let harness = ApprovalServerHarness(enabled: [.slack])
        guard let port = await harness.start() else { return }
        let body = Data("payload=%7B%7D".utf8)
        let unsigned = try await WebhookClient.send(port: port, path: "/approvals/slack", body: body)
        #expect(unsigned.status == 401)
        let wrong = try await WebhookClient.send(
            port: port, path: "/approvals/slack",
            headers: ApprovalServerHarness.slackHeaders(body: body, secret: "nope"), body: body
        )
        #expect(wrong.status == 401)
        let signed = try await WebhookClient.send(
            port: port, path: "/approvals/slack", headers: ApprovalServerHarness.slackHeaders(body: body), body: body
        )
        #expect(signed.status == 200)
        #expect(signed.body.isEmpty)
        try await poll("after-response work") { await harness.processed.items == ["slack"] }
        await harness.server.stop()
    }

    @Test("Discord: a signed PING gets PONG; a bad signature is 401")
    func discordPing() async throws {
        let harness = ApprovalServerHarness(enabled: [.discord])
        guard let port = await harness.start() else { return }
        let body = Data(#"{"type":1}"#.utf8)
        let stamp = String(Int(ApprovalServerHarness.now.timeIntervalSince1970))
        let signature = try ApprovalServerHarness.discordKey.signature(for: Data(stamp.utf8) + body).hexString
        let pong = try await WebhookClient.send(port: port, path: "/approvals/discord", headers: [
            "Content-Type": "application/json", "X-Signature-Ed25519": signature, "X-Signature-Timestamp": stamp,
        ], body: body)
        #expect(pong.status == 200)
        #expect(pong.json == ["type": 1])
        let forged = try await WebhookClient.send(port: port, path: "/approvals/discord", headers: [
            "X-Signature-Ed25519": String(repeating: "0", count: 128), "X-Signature-Timestamp": stamp,
        ], body: body)
        #expect(forged.status == 401)
        await harness.server.stop()
    }

    @Test("over 120 a minute (here 3) every request is 429 with Retry-After until the window passes")
    func overallRateLimit() async throws {
        let harness = ApprovalServerHarness(configuration: .init(port: 0, requestsPerMinute: 3), enabled: [])
        guard let port = await harness.start() else { return }
        for _ in 0 ..< 3 {
            #expect(try await WebhookClient.send("GET", port: port, path: "/nothing").status == 404)
        }
        let limited = try await WebhookClient.send("GET", port: port, path: "/nothing")
        #expect(limited.status == 429)
        #expect(limited.response.value(forHTTPHeaderField: "Retry-After") == "60")
        #expect(try await WebhookClient.send("GET", port: port, path: "/approvals/health").status == 429)
        await harness.clock.advance(by: 60)
        #expect(try await WebhookClient.send("GET", port: port, path: "/nothing").status == 404)
        await harness.server.stop()
    }

    @Test("over 10 a minute on health (here 2) is 429; health is otherwise an empty 204")
    func healthRateLimit() async throws {
        let harness = ApprovalServerHarness(configuration: .init(port: 0, healthRequestsPerMinute: 2), enabled: [])
        guard let port = await harness.start() else { return }
        let ok = try await WebhookClient.send("GET", port: port, path: "/approvals/health?check=1")
        #expect(ok.status == 204)
        #expect(ok.body.isEmpty)
        #expect(try await WebhookClient.send("GET", port: port, path: "/approvals/health").status == 204)
        #expect(try await WebhookClient.send("GET", port: port, path: "/approvals/health").status == 429)
        await harness.server.stop()
    }

    @Test("a body over the cap is 413 before it is read")
    func bodyCap() async throws {
        let harness = ApprovalServerHarness(configuration: .init(port: 0, maxBodyBytes: 16), enabled: [.slack])
        guard let port = await harness.start() else { return }
        let reply = try await WebhookClient.send(port: port, path: "/approvals/slack", body: Data(count: 64))
        #expect(reply.status == 413)
        await harness.server.stop()
    }

    @Test("the reachability nonce round trip passes only when this listener received the nonce")
    func reachability() async throws {
        let harness = ApprovalServerHarness(enabled: [.slack])
        guard let port = await harness.start() else { return }
        let check = ReachabilityCheck(
            transport: LoopbackTransport(port: port),
            server: harness.server,
            clock: harness.clock
        )
        let result = await check.run(publicURL: "https://mac.tail0000.ts.net")
        #expect(result == .reachable(host: "mac.tail0000.ts.net", at: ApprovalServerHarness.now))

        // Something else at the hostname answers 204, but the nonce never arrives: not reachable.
        let impostor = ReachabilityCheck(
            transport: AnyAnswer(status: 204),
            server: harness.server,
            clock: harness.clock
        )
        #expect(await impostor.run(publicURL: "https://mac.tail0000.ts.net")
            == .notReachable(host: "mac.tail0000.ts.net", cause: .notForwarded))
        #expect(ReachabilityCheck.cause(of: .connection("A server with the specified hostname could not be found. "
                + "(URLError -1003)")) == .dns)
        #expect(ReachabilityCheck.cause(of: .timeout) == .timeout)
        #expect(ReachabilityCheck.cause(of: .tls("x")) == .tls)
        for line in harness.lines.all {
            #expect(!line.contains("check="))
            #expect(!line.contains("ts.net"))
        }
        try await poll("the health log line") {
            harness.lines.all.contains { $0.hasPrefix("approvals: /approvals/health 204 ") }
        }
        await harness.server.stop()
    }
}

/// A transport that answers every request with `status` without sending anything.
struct AnyAnswer: HTTPTransport {
    let status: Int

    func perform(_: URLRequest, options _: HTTPTransportOptions) async throws -> HTTPTransportResponse {
        HTTPTransportResponse(status: status, headers: [:], body: Data(), duration: 0)
    }
}
