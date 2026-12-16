// WebhookResponseStandardTests — every error the Webhook listener sends is an RFC 9457 problem document; `detail`
// only after a correct secret; the 401 is the same bytes for every cause (ADR 0046 §10, amending ADR 0020).

import FlowEngine
@testable import FlowServices
import Foundation
import Testing

/// A secret store whose every read fails.
private actor FailingSecretStore: SecretStore {
    struct Failure: Error {}

    func secret(named _: String) throws -> String? {
        throw Failure()
    }

    func setSecret(_: String, named _: String) {}
    func deleteSecret(named _: String) {}
    func names() -> [String] {
        []
    }
}

@Suite("Webhook response standard (ADR 0046 §10)", .timeLimit(.minutes(1)))
struct WebhookResponseStandardTests {
    /// Splits a raw reply into its status line plus header fields and its body.
    private static func split(_ reply: Data) throws -> (head: String, body: Data) {
        let marker = Data("\r\n\r\n".utf8)
        let range = try #require(reply.firstRange(of: marker))
        let head = try #require(String(data: reply[..<range.lowerBound], encoding: .utf8))
        return (head, Data(reply[range.upperBound...]))
    }

    private static func raw(_ port: UInt16, _ request: String) async throws -> Data {
        try await WebhookClient.raw(port: port, send: Data(request.utf8))
    }

    private static func problem(_ code: Int, _ title: String, detail: String? = nil) -> Data {
        let detailPart = detail.map { #""detail":"\#($0)","# } ?? ""
        return Data(#"{\#(detailPart)"status":\#(code),"title":"\#(title)","type":"about:blank"}"#.utf8)
    }

    @Test("Problem bodies are sorted, compact, and carry type, title and status only unless a detail is given")
    func problemShape() {
        let plain = HTTPResponse.problem(.contentTooLarge)
        #expect(plain.body == Self.problem(413, "Content Too Large"))
        #expect(plain.contentType == "application/problem+json")
        let detailed = HTTPResponse.problem(.badRequest, detail: "The body is not valid JSON.")
        #expect(detailed.body == Self.problem(400, "Bad Request", detail: "The body is not valid JSON."))
        let bytes = (String(bytes: HTTPResponseWriter.bytes(for: plain), encoding: .utf8) ?? "")
        #expect(bytes.contains("\r\nContent-Type: application/problem+json\r\n"))
        // Success bodies keep JSON.
        let accepted = (String(bytes: HTTPResponseWriter.bytes(for: WebhookServer.response(
            for: .accepted(runID: "r")
        )), encoding: .utf8) ?? "")
        #expect(accepted.contains("\r\nContent-Type: application/json; charset=utf-8\r\n"))
        #expect(accepted.hasSuffix(#"{"run_id":"r"}"#))
    }

    @Test("Missing secret, wrong secret and unknown path get byte-identical 401 problem answers, no WWW-Authenticate")
    func unauthorizedIsByteIdentical() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let replies = try await [
            Self.raw(port, "POST /hooks/deploy HTTP/1.1\r\nHost: x\r\n\r\n"),
            Self.raw(port, "POST /hooks/deploy?secret=wrong HTTP/1.1\r\nHost: x\r\n\r\n"),
            Self.raw(port, "POST /hooks/deploy HTTP/1.1\r\nHost: x\r\nX-Sereno-Secret: wrong\r\n\r\n"),
            Self.raw(port, "POST /hooks/unknown HTTP/1.1\r\nHost: x\r\n\r\n"),
            Self.raw(port, "POST /hooks/unknown?secret=s3cret HTTP/1.1\r\nHost: x\r\n\r\n"),
        ]
        let first = try #require(replies.first)
        for reply in replies {
            #expect(reply == first)
            let (head, body) = try Self.split(reply)
            #expect(body == Self.problem(401, "Unauthorized"))
            #expect(!head.lowercased().contains("www-authenticate"))
        }
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("405 is a problem with Allow, only after a correct secret")
    func methodNotAllowed() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start(["path": "deploy", "secret": "hook_secret", "methods": ["POST"]])
        else { return }
        let (head, body) = try await Self.split(Self.raw(port, "GET /hooks/deploy?secret=s3cret HTTP/1.1\r\n\r\n"))
        #expect(head.hasPrefix("HTTP/1.1 405 "))
        #expect(head.contains("\r\nAllow: POST"))
        #expect(body == Self.problem(405, "Method Not Allowed"))
        await harness.server.stop()
    }

    @Test("Parser refusals (400, 413, 431, 501) are problems without a detail")
    func parserRefusals() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, maxBodyBytes: 4, maxHeaderCount: 3))
        guard let port = try await harness.start() else { return }
        let cases: [(String, Data)] = [
            ("NONSENSE\r\n\r\n", Self.problem(400, "Bad Request")),
            ("POST /hooks/deploy HTTP/1.1\r\nContent-Length: 5\r\n\r\n", Self.problem(413, "Content Too Large")),
            (
                "POST /hooks/deploy HTTP/1.1\r\nA: 1\r\nB: 2\r\nC: 3\r\nD: 4\r\n\r\n",
                Self.problem(431, "Request Header Fields Too Large")
            ),
            ("POST /hooks/deploy HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n", Self.problem(501, "Not Implemented")),
        ]
        for (request, expected) in cases {
            let (head, body) = try await Self.split(Self.raw(port, request))
            #expect(body == expected, "\(head)")
            #expect(head.contains("\r\nContent-Type: application/problem+json\r\n"))
        }
        await harness.server.stop()
    }

    @Test("Invalid JSON after a correct secret is 400 with the detail; a run failure is 500 with its message")
    func detailsAfterTheSecret() async throws {
        let harness = WebhookHarness(outcome: { _ in .failed("The run could not start.") })
        guard let port = try await harness.start() else { return }
        let invalid = try await Self.split(Self.raw(
            port,
            "POST /hooks/deploy?secret=s3cret HTTP/1.1\r\nContent-Type: application/json\r\nContent-Length: 1\r\n\r\n{"
        ))
        #expect(invalid.body == Self.problem(400, "Bad Request", detail: "The body is not valid JSON."))
        let failed = try await Self.split(Self.raw(port, "POST /hooks/deploy?secret=s3cret HTTP/1.1\r\n\r\n"))
        #expect(failed.body == Self.problem(500, "Internal Server Error", detail: "The run could not start."))
        await harness.server.stop()
    }

    @Test("A secret store that fails is a 500 problem with no detail")
    func secretStoreFailure() async throws {
        let server = WebhookServer(
            secrets: FailingSecretStore(),
            clock: ManualClock(now: WebhookHarness.epoch),
            configuration: .init(port: 0),
            handler: { _ in .accepted(runID: "r") }
        )
        try await server.register(
            flowID: FlowID(), actionID: ActionID(), slug: "hook", flowSlug: "garage",
            config: ["path": "deploy", "secret": "hook_secret"]
        )
        guard let port = await WebhookHarness.port(of: server) else { return }
        let (_, body) = try await Self.split(Self.raw(port, "POST /hooks/deploy?secret=x HTTP/1.1\r\n\r\n"))
        #expect(body == Self.problem(500, "Internal Server Error"))
        await server.stop()
    }

    @Test("429 is a problem whose Retry-After is the seconds until the window admits again")
    func retryAfterCountsDown() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, rateLimitPerMinute: 2), limitsLoopback: true)
        guard let port = try await harness.start() else { return }
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 202)
        await harness.clock.advance(by: 10)
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 202)
        await harness.clock.advance(by: 15.5)
        let limited = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret")
        #expect(limited.status == 429)
        // The first request leaves the window at 60 s; it is 25.5 s now, so 34.5 s, rounded up.
        #expect(limited.response.value(forHTTPHeaderField: "Retry-After") == "35")
        #expect(limited.json == ["type": "about:blank", "title": "Too Many Requests", "status": 429])
        await harness.clock.advance(by: 35)
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 202)
        await harness.server.stop()
    }

    @Test("retryAfter is at least one second")
    func retryAfterFloor() {
        var limiter = WebhookRateLimiter(limit: 1, window: 60)
        let start = WebhookHarness.epoch
        let admitted = limiter.admit("a", at: start)
        #expect(admitted)
        #expect(limiter.retryAfter("a", at: start.addingTimeInterval(59.99)) == 1)
        #expect(limiter.retryAfter("a", at: start) == 60)
        #expect(limiter.retryAfter("unknown", at: start) == 1)
    }
}
