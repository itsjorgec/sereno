// WebhookHardeningTests — the pre-launch hardening of the Webhook listener: header count, path enumeration,
// LAN rate limit, response hygiene, logging (ADR 0026 "Hardening (2026-11-15)").

import FlowEngine
@testable import FlowServices
import Foundation
import Network
import Testing

/// Counts lookups per name, answering from a fixed map.
private actor CountingSecretStore: SecretStore {
    private let values: [String: String]
    private(set) var lookups: [String] = []

    init(_ values: [String: String]) {
        self.values = values
    }

    func secret(named name: String) -> String? {
        lookups.append(name)
        return values[name]
    }

    func setSecret(_: String, named _: String) {}
    func deleteSecret(named _: String) {}
    func names() -> [String] {
        Array(values.keys)
    }
}

@Suite("Webhook hardening (ADR 0026, 2026-11-15)", .timeLimit(.minutes(1)))
struct WebhookHardeningTests {
    private static func raw(_ port: UInt16, _ request: String) async throws -> String {
        let bytes = try await WebhookClient.raw(port: port, send: Data(request.utf8))
        return try #require(String(bytes: bytes, encoding: .utf8))
    }

    // MARK: 1. Body cap

    @Test("A declared body over the cap is 413 with Connection: close before any body byte is read; no Flow runs")
    func bodyCapAnsweredBeforeTheBody() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, maxBodyBytes: 1 << 20))
        guard let port = try await harness.start() else { return }
        // Only the head is sent: the server must answer without waiting for 2 MiB that never come.
        let reply = try await Self.raw(
            port,
            "POST /hooks/deploy?secret=s3cret HTTP/1.1\r\nHost: x\r\nContent-Length: \(2 << 20)\r\n\r\n"
        )
        #expect(reply.hasPrefix("HTTP/1.1 413 "))
        #expect(reply.contains("\r\nConnection: close\r\n"))
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    // MARK: 2. Header block cap

    @Test("More than maxHeaderCount header fields is 431; exactly the limit parses")
    func headerCount() {
        func request(fields: Int) -> String {
            "GET /x HTTP/1.1\r\n" + (0 ..< fields).map { "X-\($0): v\r\n" }.joined() + "\r\n"
        }
        var atLimit = HTTPRequestParser(maxHeaderBytes: 16 << 10, maxBodyBytes: 0, maxHeaderCount: 100)
        guard case let .complete(parsed) = atLimit.append(Data(request(fields: 100).utf8)) else {
            Issue.record("100 fields should parse")
            return
        }
        #expect(parsed.headers.count == 100)
        var over = HTTPRequestParser(maxHeaderBytes: 16 << 10, maxBodyBytes: 0, maxHeaderCount: 100)
        #expect(over.append(Data(request(fields: 101).utf8)) == .failed(.headerFieldsTooLarge))
        #expect(WebhookServerConfiguration().maxHeaderCount == 100)
        #expect(WebhookServerConfiguration().maxHeaderBytes == 16 << 10)
        #expect(WebhookServerConfiguration().readTimeout == 10)
    }

    @Test("The server answers 431 to a request with too many header fields, and the Flow never runs")
    func headerCountOverTheWire() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, maxHeaderCount: 5))
        guard let port = try await harness.start() else { return }
        let fields = (0 ..< 6).map { "X-\($0): v\r\n" }.joined()
        let reply = try await Self.raw(port, "POST /hooks/deploy?secret=s3cret HTTP/1.1\r\n\(fields)\r\n")
        #expect(reply.hasPrefix("HTTP/1.1 431 "))
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("A client that sends half a request and stalls is closed at the read deadline (slowloris)")
    func slowClientIsClosed() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        async let reply = WebhookClient.raw(port: port, send: Data("POST /hooks/deploy HTTP/1.1\r\nHost: x".utf8))
        await waitForSleeper(on: harness.clock, deadline: WebhookHarness.epoch.addingTimeInterval(10))
        await harness.clock.advance(by: 10)
        // A started request that times out is closed without an answer and without being routed.
        #expect(try await reply.isEmpty)
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    // MARK: 3. No path enumeration

    @Test("Unknown path, missing secret, wrong secret and wrong method all get byte-identical 401s")
    func noPathEnumeration() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let requests = [
            "POST /hooks/deploy HTTP/1.1\r\nHost: x\r\n\r\n",
            "POST /hooks/deploy?secret=wrong HTTP/1.1\r\nHost: x\r\n\r\n",
            "POST /hooks/deploy HTTP/1.1\r\nHost: x\r\nX-Sereno-Secret: wrong\r\n\r\n",
            "DELETE /hooks/deploy HTTP/1.1\r\nHost: x\r\n\r\n",
            "POST /hooks/nothing-here HTTP/1.1\r\nHost: x\r\n\r\n",
            "POST /hooks/nothing-here?secret=s3cret HTTP/1.1\r\nHost: x\r\n\r\n",
            "GET /favicon.ico HTTP/1.1\r\nHost: x\r\n\r\n",
            "POST / HTTP/1.1\r\nHost: x\r\nX-Sereno-Secret: s3cret\r\n\r\n",
        ]
        let body = #"{"status":401,"title":"Unauthorized","type":"about:blank"}"#
        let expected = "HTTP/1.1 401 Unauthorized\r\nContent-Type: application/problem+json\r\n"
            + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
        for request in requests {
            #expect(try await Self.raw(port, request) == expected, "\(request.prefix(40))")
        }
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("An unknown path costs the same one secret-store lookup as a known one, and never reports a credential use")
    func unknownPathDoesTheSameWork() async throws {
        let store = CountingSecretStore(["hook_secret": "s3cret"])
        let used = CredentialUseRecorder()
        let server = WebhookServer(
            secrets: store,
            clock: ManualClock(now: WebhookHarness.epoch),
            configuration: .init(port: 0),
            onCredentialUsed: { await used.record($0) },
            handler: { _ in .accepted(runID: "r") }
        )
        try await server.register(
            flowID: FlowID(),
            actionID: ActionID(),
            slug: "hook",
            flowSlug: "garage",
            config: ["path": "deploy", "secret": "hook_secret"]
        )
        guard let port = await WebhookHarness.port(of: server) else { return }
        _ = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=wrong")
        _ = try await WebhookClient.send(port: port, path: "/hooks/missing?secret=wrong")
        _ = try await WebhookClient.send(port: port, path: "/elsewhere")
        #expect(await store.lookups == [
            "hook_secret", WebhookServer.decoyCredentialName, WebhookServer.decoyCredentialName,
        ])
        #expect(await used.names.isEmpty)
        #expect(WebhookServer.decoySecret.count == 43)
        await server.stop()
    }

    @Test("Supplying the decoy secret to an unknown path is still 401")
    func decoySecretOpensNothing() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let result = try await WebhookClient.send(
            port: port,
            path: "/hooks/nope",
            headers: ["X-Sereno-Secret": WebhookServer.decoySecret]
        )
        #expect(result.status == 401)
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("constantTimeEquals folds the length check in and reads every expected byte")
    func constantTimeShape() {
        let expected = Array(String(repeating: "a", count: 43).utf8)
        #expect(!WebhookEvent.constantTimeEquals(expected + [0], expected))
        #expect(!WebhookEvent.constantTimeEquals(Array(expected.dropLast()), expected))
        #expect(!WebhookEvent.constantTimeEquals([UInt8](repeating: 0, count: 43), expected))
        // A prefix that matches for 42 bytes and then differs is still unequal.
        #expect(!WebhookEvent.constantTimeEquals(Array(expected.dropLast()) + [0x62], expected))
        #expect(WebhookEvent.constantTimeEquals(expected, expected))
    }

    // MARK: 4. Rate limit

    @Test("The limiter admits `limit` requests per address in a sliding window and does not count refusals")
    func limiterWindow() {
        var limiter = WebhookRateLimiter(limit: 3, window: 60)
        let start = WebhookHarness.epoch
        let steps: [(String, TimeInterval)] = [
            ("10.0.0.2", 0), ("10.0.0.2", 1), ("10.0.0.2", 2), ("10.0.0.2", 10), ("10.0.0.2", 59),
            ("10.0.0.3", 10), // another address has its own budget
            // The first request leaves the window at 60 s; the refusals at 10 s and 59 s were never counted.
            ("10.0.0.2", 60.5), ("10.0.0.2", 60.6), ("10.0.0.2", 61.5),
        ]
        let admitted = steps.map { limiter.admit($0.0, at: start.addingTimeInterval($0.1)) }
        #expect(admitted == [true, true, true, false, false, true, true, false, true])
    }

    @Test("The limiter tracks at most maxAddresses addresses, dropping the stalest first")
    func limiterIsBounded() {
        var limiter = WebhookRateLimiter(limit: 1, window: 60, maxAddresses: 3)
        let start = WebhookHarness.epoch
        for index in 0 ..< 10 {
            let admitted = limiter.admit("10.0.0.\(index)", at: start.addingTimeInterval(Double(index)))
            #expect(admitted)
            #expect(limiter.trackedAddresses <= 3)
        }
        // 10.0.0.9 is newest and still limited; 10.0.0.0 was evicted.
        let newest = limiter.admit("10.0.0.9", at: start.addingTimeInterval(10))
        let evicted = limiter.admit("10.0.0.0", at: start.addingTimeInterval(10))
        #expect(!newest)
        #expect(evicted)
    }

    @Test("Only LAN callers on a LAN-bound listener are limited; loopback never is")
    func limiterKeys() throws {
        let lan = try NWEndpoint.hostPort(host: .ipv4(#require(IPv4Address("192.168.1.20"))), port: 50000)
        let loop4 = NWEndpoint.hostPort(host: .ipv4(.loopback), port: 50001)
        let loopOther = try NWEndpoint.hostPort(host: .ipv4(#require(IPv4Address("127.0.0.2"))), port: 1)
        let loop6 = NWEndpoint.hostPort(host: .ipv6(.loopback), port: 50002)
        let mapped = try NWEndpoint.hostPort(host: .ipv6(#require(IPv6Address("::ffff:127.0.0.1"))), port: 3)
        let lan6 = try NWEndpoint.hostPort(host: .ipv6(#require(IPv6Address("fe80::1"))), port: 4)
        #expect(WebhookRateLimiter.key(for: lan, bindLAN: true) == "192.168.1.20")
        #expect(WebhookRateLimiter.key(for: lan6, bindLAN: true) != nil)
        #expect(WebhookRateLimiter.key(for: lan, bindLAN: false) == nil)
        for endpoint in [loop4, loopOther, loop6, mapped] {
            #expect(WebhookRateLimiter.key(for: endpoint, bindLAN: true) == nil, "\(endpoint)")
            #expect(WebhookRateLimiter.isLoopback(endpoint))
        }
        #expect(!WebhookRateLimiter.isLoopback(lan))
        #expect(WebhookRateLimiter.key(for: loop4, bindLAN: false, includingLoopback: true) == "127.0.0.1")
        #expect(WebhookServerConfiguration().rateLimitPerMinute == 60)
    }

    @Test("Over the limit a caller gets 429 with Retry-After and no Flow runs; a minute later it is admitted")
    func rateLimitOverTheWire() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, rateLimitPerMinute: 2), limitsLoopback: true)
        guard let port = try await harness.start() else { return }
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 202)
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=wrong").status == 401)
        let limited = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret")
        #expect(limited.status == 429)
        #expect(limited.json == ["type": "about:blank", "title": "Too Many Requests", "status": 429])
        #expect(limited.response.value(forHTTPHeaderField: "Retry-After") == "60")
        #expect(limited.response.value(forHTTPHeaderField: "Connection") == "close")
        #expect(await harness.recorder.fires.count == 1)
        await harness.clock.advance(by: 61)
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 202)
        await harness.server.stop()
    }

    @Test("A loopback-only listener never limits loopback callers")
    func loopbackIsNotLimited() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, rateLimitPerMinute: 1))
        guard let port = try await harness.start() else { return }
        for _ in 0 ..< 4 {
            #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 202)
        }
        await harness.server.stop()
    }

    // MARK: 5. Response hygiene

    @Test("Error responses carry no Server or Date banner, no Flow name, and always Connection: close")
    func responseHygiene() async throws {
        let harness = WebhookHarness(
            configuration: .init(port: 0, maxBodyBytes: 4),
            outcome: { _ in .failed("The run failed (http_status).") }
        )
        guard let port = try await harness.start() else { return }
        let replies = try await [
            Self.raw(port, "POST /hooks/deploy HTTP/1.1\r\n\r\n"), // 401
            Self.raw(port, "POST /hooks/deploy HTTP/1.1\r\nContent-Length: 5\r\n\r\n"), // 413
            Self.raw(port, "NONSENSE\r\n\r\n"), // 400
            Self.raw(port, "POST /hooks/deploy HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"), // 501
            Self.raw(port, "POST /hooks/deploy?secret=s3cret HTTP/1.1\r\n\r\n"), // 500 from the handler
        ]
        for reply in replies {
            let head = reply.components(separatedBy: "\r\n\r\n").first ?? ""
            let names = head.components(separatedBy: "\r\n").dropFirst()
                .compactMap { $0.split(separator: ":").first.map { $0.lowercased() } }
            #expect(Set(names).isSubset(of: ["content-type", "content-length", "connection"]), "\(head)")
            #expect(head.contains("\r\nConnection: close"))
            #expect(!reply.contains("garage"))
            #expect(!reply.contains("s3cret"))
        }
        #expect(replies.map { String($0.prefix(12)) } == [
            "HTTP/1.1 401", "HTTP/1.1 413", "HTTP/1.1 400", "HTTP/1.1 501", "HTTP/1.1 500",
        ])
        await harness.server.stop()
    }

    // MARK: 6. Logging

    @Test("The request log line names method, path, status and loopback, never the secret, a header or the body")
    func logLine() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let marker = "log-\(UUID().uuidString.prefix(8).lowercased())"
        _ = try await WebhookClient.send(
            port: port,
            path: "/hooks/deploy?secret=s3cret&\(marker)=q",
            headers: ["X-Marker": "header-\(marker)"],
            body: Data("body-\(marker)".utf8)
        )
        _ = try await WebhookClient.send(port: port, path: "/hooks/\(marker)")
        await harness.server.stop()
        let lines = LogCollector(maxEntries: 2000).collect().entries
            .filter { $0.category == "webhook" }.map(\.message)
        let known = lines.filter { $0.hasPrefix("POST /hooks/deploy 202") }
        let unknown = lines.filter { $0.contains("/hooks/\(marker)") }
        guard !known.isEmpty, !unknown.isEmpty else {
            withKnownIssue("info-level lines are not readable from OSLogStore in this environment") {
                Issue.record("no webhook log lines found")
            }
            return
        }
        #expect(known.allSatisfy { $0 == "POST /hooks/deploy 202 loopback=true" })
        #expect(unknown.allSatisfy { $0 == "POST /hooks/\(marker) 401 loopback=true" })
        for line in lines {
            #expect(!line.contains("s3cret"))
            #expect(!line.contains("header-\(marker)"))
            #expect(!line.contains("body-\(marker)"))
            #expect(!line.contains("\(marker)=q"))
        }
    }
}
