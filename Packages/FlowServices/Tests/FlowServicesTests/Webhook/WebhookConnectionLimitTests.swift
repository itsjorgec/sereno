// WebhookConnectionLimitTests — the listener keeps accepting connections for its whole life, bounds how many it
// serves at once, and counts malformed requests against the LAN rate limit (security review 2026-11-15, ADR 0026
// "Hardening (2026-11-15)" rows 7 and 8).

import FlowEngine
@testable import FlowServices
import Foundation
import Network
import Testing

@Suite("Webhook connection limit (security review 2026-11-15)", .timeLimit(.minutes(1)))
struct WebhookConnectionLimitTests {
    /// Polls `condition` every 5 ms for at most `testWaitLimit`, recording an issue on timeout.
    private static func waitUntil(
        _ what: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ condition: () async -> Bool
    ) async {
        let deadline = ContinuousClock.now + testWaitLimit
        while ContinuousClock.now < deadline {
            if await condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting for \(what)", sourceLocation: sourceLocation)
    }

    /// A TCP connection that sends nothing, so the server holds it until its (manual-clock) read deadline.
    private static func idleConnection(port: UInt16) throws -> NWConnection {
        let connection = try NWConnection(
            host: "127.0.0.1",
            port: #require(NWEndpoint.Port(rawValue: port)),
            using: .tcp
        )
        connection.start(queue: DispatchQueue(label: "webhook-idle-client"))
        return connection
    }

    @Test("More requests than maxConnections, one after another, all get an answer")
    func sequentialRequestsBeyondTheLimit() async throws {
        let harness = WebhookHarness()
        #expect(WebhookServerConfiguration().maxConnections == 32)
        guard let port = try await harness.start() else { return }
        var statuses: [Int] = []
        for _ in 0 ..< 40 {
            try await statuses.append(WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status)
        }
        #expect(statuses == Array(repeating: 202, count: 40))
        #expect(await harness.recorder.fires.count == 40)
        await harness.server.stop()
    }

    @Test("At maxConnections open, one more is closed at once; after one finishes the next is served")
    func concurrentConnectionsAreBounded() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let limit = harness.server.configuration.maxConnections
        var idle: [NWConnection] = []
        defer {
            for connection in idle {
                connection.cancel()
            }
        }
        for _ in 0 ..< limit {
            try idle.append(Self.idleConnection(port: port))
        }
        await Self.waitUntil("\(limit) idle connections to be served") {
            await harness.server.openConnectionCount == limit
        }
        // One over the limit: closed without an answer, and the server still holds exactly `limit`.
        let refused = try await WebhookClient.raw(port: port, send: Data("GET / HTTP/1.1\r\n\r\n".utf8))
        #expect(refused.isEmpty)
        #expect(await harness.server.openConnectionCount == limit)
        // One idle client leaves; its slot frees and the next caller is served as usual.
        idle.removeFirst().cancel()
        await Self.waitUntil("a slot to free") {
            await harness.server.openConnectionCount == limit - 1
        }
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 202)
        #expect(await harness.recorder.fires.count == 1)
        await harness.server.stop()
    }

    @Test("Malformed requests count against the LAN rate limit and, over it, are answered 429")
    func malformedRequestsAreRateLimited() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, rateLimitPerMinute: 2), limitsLoopback: true)
        guard let port = try await harness.start() else { return }
        func raw(_ request: String) async throws -> String {
            let bytes = try await WebhookClient.raw(port: port, send: Data(request.utf8))
            return try #require(String(bytes: bytes, encoding: .utf8))
        }
        #expect(try await raw("NONSENSE\r\n\r\n").hasPrefix("HTTP/1.1 400 "))
        #expect(try await raw("NONSENSE\r\n\r\n").hasPrefix("HTTP/1.1 400 "))
        let limited = try await raw("NONSENSE\r\n\r\n")
        #expect(limited.hasPrefix("HTTP/1.1 429 "))
        #expect(limited.contains("\r\nRetry-After: 60\r\n"))
        // The two malformed requests used the budget: a good one is limited too, and nothing ran.
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 429)
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }
}
