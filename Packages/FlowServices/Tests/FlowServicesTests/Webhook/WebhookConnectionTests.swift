// WebhookConnectionTests — connection-level behaviour of the Webhook listener: caps, Connection: close, read
// timeout (ADR 0020, ADR 0026 §3).

import FlowEngine
@testable import FlowServices
import Foundation
import Testing

private struct FailingSecretStore: SecretStore {
    struct Unavailable: Error {}

    func secret(named _: String) async throws -> String? {
        throw Unavailable()
    }

    func setSecret(_: String, named _: String) async throws {
        throw Unavailable()
    }

    func deleteSecret(named _: String) async throws {}

    func names() async throws -> [String] {
        []
    }
}

@Suite("WebhookServer connections (ADR 0026 §3)", .timeLimit(.minutes(1)))
struct WebhookConnectionTests {
    @Test("A body over maxBodyBytes is 413")
    func contentTooLarge() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, maxBodyBytes: 16))
        guard let port = try await harness.start() else { return }
        let result = try await WebhookClient.send(
            port: port,
            path: "/hooks/deploy?secret=s3cret",
            body: Data(String(repeating: "x", count: 17).utf8)
        )
        #expect(result.status == 413)
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("One request per connection: pipelined bytes are ignored, the answer says Connection: close, then EOF")
    func connectionClose() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let request = "POST /hooks/deploy?secret=s3cret HTTP/1.1\r\nHost: x\r\nContent-Length: 2\r\n\r\nok"
            + "POST /hooks/deploy?secret=s3cret HTTP/1.1\r\nHost: x\r\nContent-Length: 0\r\n\r\n"
        let reply = try await String(
            bytes: WebhookClient.raw(port: port, send: Data(request.utf8)),
            encoding: .utf8
        )
        let text = try #require(reply)
        #expect(text.hasPrefix("HTTP/1.1 202 Accepted\r\n"))
        #expect(text.contains("\r\nConnection: close\r\n"))
        #expect(text.components(separatedBy: "HTTP/1.1").count == 2)
        #expect(await harness.recorder.fires.count == 1)
        await harness.server.stop()
    }

    @Test("Malformed, chunked and oversized-header requests are 400, 501 and 431")
    func rejections() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, maxHeaderBytes: 128))
        guard let port = try await harness.start() else { return }
        let cases = [
            ("NONSENSE\r\n\r\n", "400"),
            ("POST /hooks/deploy HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", "501"),
            ("GET /hooks/deploy HTTP/1.1\r\nX: " + String(repeating: "a", count: 200) + "\r\n\r\n", "431"),
        ]
        for (request, code) in cases {
            let reply = try await String(
                bytes: WebhookClient.raw(port: port, send: Data(request.utf8)),
                encoding: .utf8
            )
            #expect(reply?.hasPrefix("HTTP/1.1 \(code) ") == true, "\(request.prefix(20))")
        }
        await harness.server.stop()
    }

    @Test("A HEAD request gets headers only")
    func head() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start(["path": "deploy", "secret": "hook_secret", "methods": ["HEAD"]])
        else { return }
        let reply = try await WebhookClient.raw(
            port: port,
            send: Data("HEAD /hooks/deploy?secret=s3cret HTTP/1.1\r\nHost: x\r\n\r\n".utf8)
        )
        let text = try #require(String(bytes: reply, encoding: .utf8))
        #expect(text.hasPrefix("HTTP/1.1 202 "))
        #expect(text.hasSuffix("\r\n\r\n"))
        await harness.server.stop()
    }

    @Test("A connection that sends nothing is closed after readTimeout on the injected clock")
    func readTimeout() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        async let reply = WebhookClient.raw(port: port, send: nil)
        await waitForSleeper(on: harness.clock, deadline: WebhookHarness.epoch.addingTimeInterval(10))
        await harness.clock.advance(by: 10)
        #expect(try await reply.isEmpty)
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("stop() closes a connection that is still sending its request")
    func partialAndStop() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        async let idle = WebhookClient.raw(port: port, send: Data("POST /hooks/deploy HTTP/1.1\r\n".utf8))
        await waitForSleeper(on: harness.clock, deadline: WebhookHarness.epoch.addingTimeInterval(10))
        await harness.server.stop()
        #expect(try await idle.isEmpty)
        #expect(await harness.server.state == .stopped)
    }

    @Test("A failed secret store is 500, a deleted credential is 401")
    func credentialProblems() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        try await harness.secrets.deleteSecret(named: "hook_secret")
        #expect(try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret").status == 401)
        await harness.server.stop()

        let broken = WebhookServer(
            secrets: FailingSecretStore(),
            clock: harness.clock,
            configuration: .init(port: 0)
        ) { _ in .accepted(runID: "x") }
        try await broken.register(
            flowID: FlowID(),
            actionID: ActionID(),
            slug: "hook",
            flowSlug: "garage",
            config: ["path": "p", "secret": "named"]
        )
        guard let brokenPort = await WebhookHarness.port(of: broken) else { return }
        #expect(try await WebhookClient.send(port: brokenPort, path: "/hooks/p?secret=x").status == 500)
        await #expect(throws: WebhookRegistrationError.secretStoreFailed(credential: "webhook.garage.other")) {
            try await broken.register(
                flowID: FlowID(),
                actionID: ActionID(),
                slug: "other",
                flowSlug: "garage",
                config: ["path": "q"]
            )
        }
        await broken.stop()
    }

    @Test("A port already in use leaves the server failed; the registration still succeeds")
    func portInUse() async throws {
        let first = WebhookHarness()
        guard let port = try await first.start() else { return }
        let second = WebhookHarness(configuration: .init(port: port))
        _ = try await second.server.register(
            flowID: second.flowID,
            actionID: second.actionID,
            slug: "hook",
            flowSlug: "garage",
            config: ["path": "deploy", "secret": "hook_secret"]
        )
        guard case .failed = await second.server.state else {
            await Issue.record("expected failed, got \(second.server.state)")
            await first.server.stop()
            await second.server.stop()
            return
        }
        #expect(await second.server.registrations.count == 1)
        await first.server.stop()
    }
}
