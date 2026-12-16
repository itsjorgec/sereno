// AppRuntimeWebhookListenTests — the runtime seam of the Webhook test listener (ADR 0046 §1–§7): a disabled or
// unsaved Flow captures without running, an enabled one runs and is captured, collisions, enabling while listening,
// lifetime, and nothing written to the store or reachable from MCP.

import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("AppRuntime webhook listening (ADR 0046)", .timeLimit(.minutes(1)))
struct AppRuntimeWebhookListenTests {
    static let secret = "unifi-shared-secret-1234"

    private static func flow(
        _ slug: Slug,
        name: String? = nil,
        enabled: Bool,
        config: [String: JSONValue] = ["path": "alarm", "secret": "unifi"]
    ) -> Flow {
        var flow = RuntimeHarness.flow(slug, trigger: .webhook, config)
        flow.name = name ?? slug.rawValue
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

    private static func post(_ port: UInt16, _ path: String) async throws -> HTTPResult {
        try await WebhookClient.send(
            port: port, path: path, headers: ["X-Sereno-Secret": secret, "Content-Type": "application/json"],
            body: Data(#"{"alarm":"motion"}"#.utf8)
        )
    }

    private static func captures(
        _ harness: RuntimeHarness,
        _ session: WebhookListenSession,
        count: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> [WebhookCapture] {
        try await harness.waitUntil("\(count) captures", sourceLocation: sourceLocation) {
            await (harness.runtime.webhookListenSnapshot(session: session.id)?.captures.count ?? 0) >= count
        }
        return await harness.runtime.webhookListenSnapshot(session: session.id)?.captures ?? []
    }

    private static func started() async throws -> RuntimeHarness {
        let harness = try RuntimeHarness()
        try await harness.start()
        await harness.secrets.setSecret(secret, named: "unifi")
        return harness
    }

    @Test("A disabled Flow: 200 captured, no run, no credential use, nothing stored")
    func disabledFlowCaptures() async throws {
        let harness = try await Self.started()
        let credentials = try #require(await harness.runtime.credentialRepository)
        try await credentials.upsert(CredentialRecord(name: "unifi"))
        let saved = try await harness.save(Self.flow("alarm", enabled: false))
        let session = try await harness.runtime.startWebhookListening(
            flowID: saved.id, action: Self.trigger(of: saved), flowSlug: saved.slug
        )
        #expect(session.state == .listening(watching: false))
        guard let port = await Self.port(harness) else { return }
        let reply = try await Self.post(port, "/hooks/alarm")
        #expect(reply.status == 200)
        #expect(reply.json == ["captured": true])
        let capture = try #require(try await Self.captures(harness, session, count: 1).first)
        #expect(capture.verdict == .captured)
        #expect(capture.event?["body"] == ["alarm": "motion"])
        #expect(try await harness.runs(of: saved.id).isEmpty)
        #expect(try await credentials.credential(named: "unifi")?.lastUsedAt == nil)
        #expect(try await credentials.credential(named: "unifi") != nil)
        await harness.runtime.stop()
    }

    @Test("A generated secret for an unsaved Flow is made in the secret store only; no setting is written")
    func unsavedFlowWritesNothing() async throws {
        let harness = try await Self.started()
        let draft = Self.flow("draft", enabled: false, config: ["path": "draft"])
        let session = try await harness.runtime.startWebhookListening(
            flowID: draft.id, action: Self.trigger(of: draft), flowSlug: draft.slug
        )
        #expect(session.state == .listening(watching: false))
        #expect(session.credentialName == "webhook.draft.start")
        #expect(session.secretIsGenerated)
        let database = try #require(await harness.runtime.database)
        #expect(try await database.setting("webhook.secret_owner.webhook.draft.start") == nil)
        #expect(try await harness.runtime.flowRepository?.flow(id: draft.id) == nil)
        let credentials = try #require(await harness.runtime.credentialRepository)
        #expect(try await credentials.all().isEmpty)
        await harness.runtime.stop()
    }

    @Test("An enabled Flow runs as usual and each request is captured with its run")
    func enabledFlowRunsAndCaptures() async throws {
        let harness = try await Self.started()
        let saved = try await harness.save(Self.flow("alarm", enabled: true))
        let session = try await harness.runtime.startWebhookListening(
            flowID: saved.id, action: Self.trigger(of: saved), flowSlug: saved.slug
        )
        #expect(session.state == .listening(watching: true))
        #expect(session.credentialName == "unifi")
        guard let port = await Self.port(harness) else { return }
        let reply = try await Self.post(port, "/hooks/alarm")
        #expect(reply.status == 202)
        let capture = try #require(try await Self.captures(harness, session, count: 1).first)
        #expect(capture.verdict == .ran(runID: reply.json?["run_id"]?.stringValue))
        let run = try await harness.finishedRun(of: saved.id)
        #expect(capture.runID == run.id.description)
        await harness.runtime.stop()
    }

    @Test("wait for flow result: the capture links to the run the handler started")
    func waitForResultLinksTheRun() async throws {
        let harness = try await Self.started()
        let saved = try await harness.save(Self.flow("alarm", enabled: true, config: [
            "path": "alarm", "secret": "unifi", "respond_with": "wait for flow result",
        ]))
        let session = try await harness.runtime.startWebhookListening(
            flowID: saved.id, action: Self.trigger(of: saved), flowSlug: saved.slug
        )
        guard let port = await Self.port(harness) else { return }
        let reply = try await Self.post(port, "/hooks/alarm")
        #expect(reply.status == 200)
        let capture = try #require(try await Self.captures(harness, session, count: 1).first)
        let run = try await harness.finishedRun(of: saved.id)
        #expect(capture.verdict == .ran(runID: run.id.description))
        await harness.runtime.stop()
    }

    @Test("Listen refuses a path an enabled Flow owns, naming it")
    func refusesAnEnabledOwner() async throws {
        let harness = try await Self.started()
        let owner = try await harness.save(Self.flow("owner", name: "UniFi alarm", enabled: true))
        let draft = Self.flow("draft", enabled: false)
        let session = try await harness.runtime.startWebhookListening(
            flowID: draft.id, action: Self.trigger(of: draft), flowSlug: draft.slug
        )
        #expect(session.state == .refused(.pathTaken(path: "alarm", flowID: owner.id, flowName: "UniFi alarm")))
        await harness.runtime.stop()
    }

    @Test("Enabling the Flow while listening turns the session into a watcher; disabling brings the test route back")
    func enableWhileListening() async throws {
        let harness = try await Self.started()
        var saved = try await harness.save(Self.flow("alarm", enabled: false))
        let session = try await harness.runtime.startWebhookListening(
            flowID: saved.id, action: Self.trigger(of: saved), flowSlug: saved.slug
        )
        guard let port = await Self.port(harness) else { return }
        #expect(try await Self.post(port, "/hooks/alarm").status == 200)
        saved = try await harness.runtime.setEnabled(flowID: saved.id, enabled: true)
        #expect(await harness.runtime.webhookListenSnapshot(session: session.id)?.session.state
            == .listening(watching: true))
        #expect(try await Self.post(port, "/hooks/alarm").status == 202)
        _ = try await harness.finishedRun(of: saved.id)
        saved = try await harness.runtime.setEnabled(flowID: saved.id, enabled: false)
        #expect(await harness.runtime.webhookListenSnapshot(session: session.id)?.session.state
            == .listening(watching: false))
        #expect(try await Self.post(port, "/hooks/alarm").status == 200)
        let held = try await Self.captures(harness, session, count: 3)
        #expect(held.map(\.status) == [200, 202, 200])
        await harness.runtime.stop()
    }

    @Test("Another Flow enabled on the path stops the session, naming that Flow")
    func anotherFlowTakesThePath() async throws {
        let harness = try await Self.started()
        let draft = Self.flow("draft", enabled: false)
        let session = try await harness.runtime.startWebhookListening(
            flowID: draft.id, action: Self.trigger(of: draft), flowSlug: draft.slug
        )
        let updates = await harness.runtime.webhookCaptures(session: session.id)
        let owner = try await harness.save(Self.flow("owner", name: "UniFi alarm", enabled: true))
        var last: WebhookCaptureUpdate?
        for await update in updates {
            last = update
        }
        #expect(last == .session(WebhookListenSession(
            id: session.id, flowID: draft.id, actionID: session.actionID, path: "alarm", methods: [.post],
            credentialName: "unifi", secretIsGenerated: false, startedAt: session.startedAt,
            expiresAt: session.expiresAt, bindsLoopbackOnly: true,
            state: .stopped(.problem(.pathTaken(path: "alarm", flowID: owner.id, flowName: "UniFi alarm")))
        )))
        await harness.runtime.stop()
    }

    @Test("An edit re-arms the session on the new path and keeps the list")
    func updateKeepsTheList() async throws {
        let harness = try await Self.started()
        let draft = Self.flow("draft", enabled: false)
        var action = try Self.trigger(of: draft)
        let session = await harness.runtime.startWebhookListening(
            flowID: draft.id,
            action: action,
            flowSlug: draft.slug
        )
        guard let port = await Self.port(harness) else { return }
        _ = try await Self.post(port, "/hooks/alarm")
        _ = try await Self.captures(harness, session, count: 1)
        action.config["path"] = "alarm-2"
        action.config["methods"] = ["POST", "PUT"]
        let updated = try #require(await harness.runtime.updateWebhookListening(session: session.id, action: action))
        #expect(updated.path == "alarm-2")
        #expect(updated.methods == [.post, .put])
        #expect(try await Self.post(port, "/hooks/alarm").status == 401)
        #expect(try await Self.post(port, "/hooks/alarm-2").status == 200)
        let held = try await Self.captures(harness, session, count: 2)
        #expect(held.map(\.path) == ["/hooks/alarm-2", "/hooks/alarm"])
        #expect(await harness.runtime.webhookListenSnapshot(session: session.id)?.otherPaths?
            .lastPath == "/hooks/alarm")
        await harness.runtime.stop()
    }

    @Test("Deleting the Flow and stopping the runtime end the session")
    func lifetime() async throws {
        let harness = try await Self.started()
        let saved = try await harness.save(Self.flow("alarm", enabled: false))
        let session = try await harness.runtime.startWebhookListening(
            flowID: saved.id, action: Self.trigger(of: saved), flowSlug: saved.slug
        )
        await harness.runtime.forget(flowID: saved.id)
        #expect(await harness.runtime.webhookListenSnapshot(session: session.id) == nil)
        let draft = Self.flow("draft", enabled: false)
        let other = try await harness.runtime.startWebhookListening(
            flowID: draft.id, action: Self.trigger(of: draft), flowSlug: draft.slug
        )
        let updates = await harness.runtime.webhookCaptures(session: other.id)
        await harness.runtime.stop()
        var last: WebhookCaptureUpdate?
        for await update in updates {
            last = update
        }
        guard case let .session(stopped) = last else {
            Issue.record("expected a final session update")
            return
        }
        #expect(stopped.state == .stopped(.runtimeStopped))
        let refused = try await harness.runtime.startWebhookListening(
            flowID: draft.id, action: Self.trigger(of: draft), flowSlug: draft.slug
        )
        #expect(refused.state == .refused(.notRunning))
    }

    @Test("Captures never reach the store, MCP, diagnostics or a log line with a path or header (source scan)")
    func nothingPersistsOrLeaks() throws {
        var sources = URL(filePath: #filePath)
        for _ in 0 ..< 4 {
            sources.deleteLastPathComponent()
        }
        sources = sources.appending(path: "Sources/FlowServices")
        let webhook = sources.appending(path: "Webhook")
        for file in ["WebhookTestListener.swift", "WebhookCapture.swift", "WebhookCaptureMasking.swift"] {
            let text = try String(contentsOf: webhook.appending(path: file), encoding: .utf8)
            #expect(!text.contains("import FlowStore"), "\(file)")
            #expect(!text.contains("database"), "\(file)")
            #expect(!text.contains("privacy: .private"), "\(file)")
        }
        let listener = try String(contentsOf: webhook.appending(path: "WebhookTestListener.swift"), encoding: .utf8)
        let logLines = listener.components(separatedBy: "\n")
            .filter { $0.contains("logger.") || $0.contains("\\(") && $0.contains("privacy") }
        for line in logLines {
            #expect(!line.contains("path"), "\(line)")
            #expect(!line.contains("headers"), "\(line)")
        }
        let elsewhere = try FileManager.default.subpathsOfDirectory(atPath: sources.path())
            .filter { $0.hasPrefix("MCP/") || $0.hasPrefix("Diagnostics/") }
        for file in elsewhere where file.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
            #expect(!text.contains("WebhookCapture"), "\(file)")
            #expect(!text.contains("webhookListen"), "\(file)")
        }
    }
}
