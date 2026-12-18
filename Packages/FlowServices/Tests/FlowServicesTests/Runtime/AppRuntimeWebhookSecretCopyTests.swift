// AppRuntimeWebhookSecretCopyTests — Copy and Rotate of a Webhook trigger's generated secret (ADR 0047): the value
// copied is the one the server checks, rotation refuses the old value at once and keeps a listening session's list,
// a user-chosen credential is refused, and the value never prints or reaches a log line.

import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("AppRuntime webhook secret copy and rotate (ADR 0047)", .timeLimit(.minutes(1)))
struct AppRuntimeWebhookSecretCopyTests {
    private static func flow(_ slug: Slug, enabled: Bool, config: [String: JSONValue] = ["path": "alarm"]) -> Flow {
        var flow = RuntimeHarness.flow(slug, trigger: .webhook, config)
        flow.enabled = enabled
        return flow
    }

    private static func trigger(of flow: Flow) throws -> Action {
        try #require(flow.actions.first { $0.type == .webhook })
    }

    private static func port(_ harness: RuntimeHarness) async -> UInt16? {
        if case let .listening(port) = await harness.runtime.status.webhook {
            return port
        }
        await Issue.record("the webhook listener is not up: \(harness.runtime.status.webhook)")
        return nil
    }

    private static func post(_ port: UInt16, _ path: String, secret: String) async throws -> Int {
        try await WebhookClient.send(
            port: port, path: path, headers: ["X-Sereno-Secret": secret, "Content-Type": "application/json"],
            body: Data(#"{"alarm":"motion"}"#.utf8)
        ).status
    }

    @Test("Copy returns the stored generated secret, which the server accepts")
    func copyReturnsTheCheckedValue() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        let saved = try await harness.save(Self.flow("alarm", enabled: true))
        let copied = try await harness.runtime.copyWebhookSecret(
            flowID: saved.id, action: Self.trigger(of: saved), flowSlug: saved.slug
        )
        #expect(await harness.secrets.secret(named: "webhook.alarm.start") == copied.plaintext)
        guard let port = await Self.port(harness) else { return }
        #expect(try await Self.post(port, "/hooks/alarm", secret: copied.plaintext) == 202)
        _ = try await harness.finishedRun(of: saved.id)
        await harness.runtime.stop()
    }

    @Test("Copy of a trigger never registered makes the secret first, as registration would")
    func copyMakesAMissingSecret() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        let draft = Self.flow("draft", enabled: false)
        #expect(await harness.secrets.secret(named: "webhook.draft.start") == nil)
        let copied = try await harness.runtime.copyWebhookSecret(
            flowID: draft.id, action: Self.trigger(of: draft), flowSlug: draft.slug
        )
        #expect(copied.plaintext.count == 43)
        #expect(await harness.secrets.secret(named: "webhook.draft.start") == copied.plaintext)
        let again = try await harness.runtime.copyWebhookSecret(
            flowID: draft.id, action: Self.trigger(of: draft), flowSlug: draft.slug
        )
        #expect(again.plaintext == copied.plaintext)
        await harness.runtime.stop()
    }

    @Test("Rotate stores a new value; the old one gets 401 at once and the new one runs the Flow")
    func rotateRefusesTheOldValue() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        let saved = try await harness.save(Self.flow("alarm", enabled: true))
        let action = try Self.trigger(of: saved)
        let old = try await harness.runtime.copyWebhookSecret(flowID: saved.id, action: action, flowSlug: saved.slug)
        let new = try await harness.runtime.rotateWebhookSecret(flowID: saved.id, action: action, flowSlug: saved.slug)
        #expect(new.plaintext != old.plaintext)
        #expect(await harness.secrets.secret(named: "webhook.alarm.start") == new.plaintext)
        guard let port = await Self.port(harness) else { return }
        #expect(try await Self.post(port, "/hooks/alarm", secret: old.plaintext) == 401)
        #expect(try await Self.post(port, "/hooks/alarm", secret: new.plaintext) == 202)
        _ = try await harness.finishedRun(of: saved.id)
        await harness.runtime.stop()
    }

    @Test("A listening session keeps its list across a rotation and checks the new value")
    func rotateKeepsTheListenerList() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        let draft = Self.flow("draft", enabled: false)
        let action = try Self.trigger(of: draft)
        let session = await harness.runtime.startWebhookListening(
            flowID: draft.id,
            action: action,
            flowSlug: draft.slug
        )
        #expect(session.secretIsGenerated)
        let old = try await harness.runtime.copyWebhookSecret(flowID: draft.id, action: action, flowSlug: draft.slug)
        guard let port = await Self.port(harness) else { return }
        #expect(try await Self.post(port, "/hooks/alarm", secret: old.plaintext) == 200)
        let new = try await harness.runtime.rotateWebhookSecret(flowID: draft.id, action: action, flowSlug: draft.slug)
        let rearmed = try #require(await harness.runtime.updateWebhookListening(session: session.id, action: action))
        #expect(rearmed.isListening)
        #expect(try await Self.post(port, "/hooks/alarm", secret: old.plaintext) == 401)
        #expect(try await Self.post(port, "/hooks/alarm", secret: new.plaintext) == 200)
        try await harness.waitUntil("3 captures") {
            await (harness.runtime.webhookListenSnapshot(session: session.id)?.captures.count ?? 0) >= 3
        }
        let held = await harness.runtime.webhookListenSnapshot(session: session.id)?.captures ?? []
        #expect(held.map(\.status) == [200, 401, 200])
        await harness.runtime.stop()
    }

    @Test("A Secret naming the user's credential is neither copied nor rotated")
    func refusesAUserCredential() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        await harness.secrets.setSecret("typed-by-the-user", named: "unifi")
        let saved = try await harness.save(Self.flow(
            "alarm",
            enabled: false,
            config: ["path": "alarm", "secret": "unifi"]
        ))
        let action = try Self.trigger(of: saved)
        await #expect(throws: WebhookSecretError.notGenerated) {
            try await harness.runtime.copyWebhookSecret(flowID: saved.id, action: action, flowSlug: saved.slug)
        }
        await #expect(throws: WebhookSecretError.notGenerated) {
            try await harness.runtime.rotateWebhookSecret(flowID: saved.id, action: action, flowSlug: saved.slug)
        }
        #expect(await harness.secrets.secret(named: "unifi") == "typed-by-the-user")
        await harness.runtime.stop()
    }

    @Test("A stopped runtime refuses")
    func stoppedRefuses() async throws {
        let harness = try RuntimeHarness()
        let draft = Self.flow("draft", enabled: false)
        await #expect(throws: WebhookSecretError.notRunning) {
            try await harness.runtime.copyWebhookSecret(
                flowID: draft.id, action: Self.trigger(of: draft), flowSlug: draft.slug
            )
        }
    }

    @Test("The value prints masked in descriptions, interpolations and dumps")
    func valueNeverPrints() {
        let value = WebhookSecretValue("s3cr3t-value")
        #expect(value.description == "•••")
        #expect(value.debugDescription == "•••")
        #expect(!"\(value)".contains("s3cr3t"))
        #expect(!String(reflecting: value).contains("s3cr3t"))
        var dumped = ""
        dump(value, to: &dumped)
        #expect(!dumped.contains("s3cr3t"))
    }

    @Test("Copy and Rotate log fixed words only, and MCP never reaches them (source scan)")
    func nothingLogsTheValue() throws {
        var sources = URL(filePath: #filePath)
        for _ in 0 ..< 4 {
            sources.deleteLastPathComponent()
        }
        sources = sources.appending(path: "Sources/FlowServices")
        let file = sources.appending(path: "Runtime/AppRuntime+WebhookSecretCopy.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        for line in text.components(separatedBy: "\n") where line.contains("logger.") {
            #expect(!line.contains("\\("), "\(line)")
        }
        let mcp = try FileManager.default.subpathsOfDirectory(atPath: sources.appending(path: "MCP").path())
        for path in mcp where path.hasSuffix(".swift") {
            let source = try String(contentsOf: sources.appending(path: "MCP/\(path)"), encoding: .utf8)
            #expect(!source.contains("copyWebhookSecret"), "\(path)")
            #expect(!source.contains("rotateWebhookSecret"), "\(path)")
            #expect(!source.contains("WebhookSecretValue"), "\(path)")
        }
    }
}
