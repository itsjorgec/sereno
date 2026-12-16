// WebhookTestListenerTests — the test listener over a real loopback WebhookServer: test routes, verdicts, masking,
// the rolling list, the deadline, other paths and parser failures (ADR 0046 §1–§6).

import FlowEngine
@testable import FlowServices
import Foundation
import Testing

/// A server plus its listener; flow names come from a fixed map.
struct ListenHarness {
    static let epoch = WebhookHarness.epoch
    static let secretValue = "unifi-shared-secret-1234"

    let clock = ManualClock(now: epoch)
    let secrets: InMemorySecretStore
    let recorder: FireRecorder
    let server: WebhookServer
    let listener: WebhookTestListener
    let flowID = FlowID()
    let action: Action

    init(
        configuration: WebhookServerConfiguration = .init(port: 0),
        secrets: [String: String] = ["unifi": ListenHarness.secretValue],
        config: [String: JSONValue] = ["path": "alarm", "secret": "unifi"],
        limitsLoopback: Bool = false
    ) {
        self.secrets = InMemorySecretStore(secrets)
        let recorder = FireRecorder()
        self.recorder = recorder
        server = WebhookServer(
            secrets: self.secrets, clock: clock, configuration: configuration, onCredentialUsed: nil,
            limitsLoopback: limitsLoopback
        ) { await recorder.handle($0) }
        listener = WebhookTestListener(server: server, secrets: self.secrets, clock: clock) { _ in "Other Flow" }
        action = Action(slug: "hook", type: .webhook, name: "Hook", config: config)
    }

    func listen(_ action: Action? = nil) async -> WebhookListenSession {
        await listener.start(flowID: flowID, action: action ?? self.action, flowSlug: "alarm", credentialScope: nil)
    }

    func port() async -> UInt16? {
        await WebhookHarness.port(of: server)
    }

    /// Waits until the session holds `count` captures and returns them, newest first.
    func captures(
        _ session: WebhookListenSession,
        count: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> [WebhookCapture] {
        let deadline = ContinuousClock.now + testWaitLimit
        while ContinuousClock.now < deadline {
            if let held = await listener.snapshot(session.id)?.captures, held.count >= count {
                return held
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting for \(count) captures", sourceLocation: sourceLocation)
        return await listener.snapshot(session.id)?.captures ?? []
    }

    func post(_ port: UInt16, _ path: String, headers: [String: String] = [:], body: String? = nil) async throws
        -> HTTPResult
    {
        try await WebhookClient.send(port: port, path: path, headers: headers, body: body.map { Data($0.utf8) })
    }
}

@Suite("Webhook test listener (ADR 0046)", .timeLimit(.minutes(1)))
struct WebhookTestListenerTests {
    // MARK: Test route

    @Test("A test route answers 200 {captured: true}, fires nothing, and captures the request with its event")
    func capturesOnTheTestRoute() async throws {
        let harness = ListenHarness()
        let session = await harness.listen()
        #expect(session.state == .listening(watching: false))
        #expect(session.credentialName == "unifi")
        #expect(session.methods == [.post])
        #expect(session.expiresAt == ListenHarness.epoch.addingTimeInterval(600))
        #expect(session.bindsLoopbackOnly)
        guard let port = await harness.port() else { return }
        let reply = try await harness.post(
            port, "/hooks/alarm?site=home",
            headers: ["X-Sereno-Secret": ListenHarness.secretValue, "Content-Type": "application/json"],
            body: #"{"alarm":"motion","id":"6f1e2a7b9c0d4e5f"}"#
        )
        #expect(reply.status == 200)
        #expect(reply.json == ["captured": true])
        #expect(await harness.recorder.fires.isEmpty)
        let capture = try #require(try await harness.captures(session, count: 1).first)
        #expect(capture.verdict == .captured)
        #expect(capture.status == 200)
        #expect(capture.method == "POST")
        #expect(capture.path == "/hooks/alarm")
        #expect(capture.remoteAddress == "127.0.0.1")
        #expect(capture.isLoopback)
        #expect(capture.query == ["site": "home"])
        #expect(capture.headers["x-sereno-secret"] == "•••")
        // Long hex ids survive: no pattern masking of bodies.
        #expect(capture.body == ["alarm": "motion", "id": "6f1e2a7b9c0d4e5f"])
        #expect(capture.event?["body"] == ["alarm": "motion", "id": "6f1e2a7b9c0d4e5f"])
        #expect(capture.event?["headers"]?["x-sereno-secret"] == nil)
        #expect(capture.verdict.reachedEvent)
        await harness.server.stop()
    }

    @Test("Refusals are captured with their true reason while the wire answer stays the same 401")
    func verdicts() async throws {
        let harness = ListenHarness()
        let session = await harness.listen()
        guard let port = await harness.port() else { return }
        let secret = ListenHarness.secretValue
        _ = try await harness.post(port, "/hooks/alarm")
        _ = try await harness.post(port, "/hooks/alarm?secret=nope")
        let get = try await WebhookClient.send("GET", port: port, path: "/hooks/alarm?secret=\(secret)")
        #expect(get.status == 405)
        let invalid = try await harness.post(
            port, "/hooks/alarm?secret=\(secret)", headers: ["Content-Type": "application/json"], body: "{nope"
        )
        #expect(invalid.status == 400)
        let held = try await harness.captures(session, count: 4)
        #expect(held.map(\.verdict) == [.invalidJSON, .wrongMethod(allowed: [.post]), .wrongSecret, .noSecret])
        #expect(held.map(\.status) == [400, 405, 401, 401])
        // A body that is not JSON is still shown as its text, for "Use body as sample event".
        #expect(held[0].body == "{nope")
        #expect(held[0].event == nil)
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("A 413 and a 431 to the watched path are captured with their headers and no body")
    func parserFailuresAreCaptured() async throws {
        let harness = ListenHarness(configuration: .init(port: 0, maxBodyBytes: 8, maxHeaderCount: 3))
        let session = await harness.listen()
        guard let port = await harness.port() else { return }
        let big = try await WebhookClient.raw(port: port, send: Data(
            "POST /hooks/alarm HTTP/1.1\r\nX-Source: unifi\r\nContent-Length: 4096\r\n\r\n".utf8
        ))
        #expect((String(bytes: big, encoding: .utf8) ?? "").hasPrefix("HTTP/1.1 413 "))
        let fields = try await WebhookClient.raw(port: port, send: Data(
            "POST /hooks/alarm?secret=x HTTP/1.1\r\nA: 1\r\nB: 2\r\nC: 3\r\nAuthorization: Bearer abc\r\n\r\n".utf8
        ))
        #expect((String(bytes: fields, encoding: .utf8) ?? "").hasPrefix("HTTP/1.1 431 "))
        // A malformed request to another path is neither captured nor counted.
        _ = try await WebhookClient.raw(port: port, send: Data("POST /hooks/other HTTP/1.1\r\nbad\r\n\r\n".utf8))
        let held = try await harness.captures(session, count: 2)
        #expect(held.count == 2)
        let headersTooLarge = held[0]
        let tooLarge = held[1]
        #expect(tooLarge.verdict == .tooLarge)
        #expect(tooLarge.status == 413)
        #expect(tooLarge.headers["x-source"] == "unifi")
        #expect(tooLarge.bodySize == 4096)
        #expect(tooLarge.body == "")
        #expect(headersTooLarge.verdict == .headersTooLarge)
        #expect(headersTooLarge.query["secret"] == "•••")
        #expect(headersTooLarge.headers.count == 3)
        #expect(await harness.listener.snapshot(session.id)?.otherPaths == nil)
        await harness.server.stop()
    }

    @Test("A rate-limited request to the watched path is captured as rateLimited")
    func rateLimitedIsCaptured() async throws {
        let harness = ListenHarness(configuration: .init(port: 0, rateLimitPerMinute: 1), limitsLoopback: true)
        let session = await harness.listen()
        guard let port = await harness.port() else { return }
        _ = try await harness.post(port, "/hooks/alarm?secret=\(ListenHarness.secretValue)")
        let limited = try await harness.post(port, "/hooks/alarm?secret=\(ListenHarness.secretValue)")
        #expect(limited.status == 429)
        let held = try await harness.captures(session, count: 2)
        #expect(held.map(\.verdict) == [.rateLimited, .captured])
        #expect(held[0].status == 429)
        await harness.server.stop()
    }

    // MARK: Rolling list, other paths

    @Test("The list keeps the newest 20")
    func rollingCap() async throws {
        let harness = ListenHarness()
        let session = await harness.listen()
        guard let port = await harness.port() else { return }
        for index in 0 ..< 23 {
            _ = try await harness.post(port, "/hooks/alarm?n=\(index)&secret=\(ListenHarness.secretValue)")
        }
        try await Task.sleep(for: .milliseconds(50))
        let held = try await harness.captures(session, count: 20)
        #expect(held.count == 20)
        #expect(held.first?.query["n"] == "22")
        #expect(held.last?.query["n"] == "3")
        await harness.server.stop()
    }

    @Test("Requests to paths nothing owns are counted with the last path; owned paths are not")
    func otherPaths() async throws {
        let harness = ListenHarness()
        let session = await harness.listen()
        try await harness.server.register(
            flowID: FlowID(), actionID: ActionID(), slug: "x", flowSlug: "other", config: [
                "path": "owned",
                "secret": "unifi",
            ]
        )
        guard let port = await harness.port() else { return }
        _ = try await harness.post(port, "/hooks/unifi_alarm?secret=leak")
        _ = try await harness.post(port, "/hooks/owned")
        _ = try await harness.post(port, "/hooks/unifi_alarm2")
        let deadline = ContinuousClock.now + testWaitLimit
        while await harness.listener.snapshot(session.id)?.otherPaths?.count != 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let others = try #require(await harness.listener.snapshot(session.id)?.otherPaths)
        #expect(others.count == 2)
        #expect(others.lastPath == "/hooks/unifi_alarm2")
        #expect(others.lastAt == ListenHarness.epoch)
        #expect(await harness.listener.snapshot(session.id)?.captures.isEmpty == true)
        await harness.server.stop()
    }

    // MARK: Lifetime

    @Test("A session stops at its deadline; extending restarts the clock; the test route goes with it")
    func deadlineAndExtend() async throws {
        let harness = ListenHarness()
        let session = await harness.listen()
        let updates = await harness.listener.updates(session.id)
        await waitForSleeper(on: harness.clock, deadline: ListenHarness.epoch.addingTimeInterval(600))
        await harness.clock.advance(by: 300)
        let extended = try #require(await harness.listener.extend(session.id))
        #expect(extended.expiresAt == ListenHarness.epoch.addingTimeInterval(900))
        await waitForSleeper(on: harness.clock, deadline: ListenHarness.epoch.addingTimeInterval(900))
        await harness.clock.advance(by: 301) // past the first deadline: still listening
        try await Task.sleep(for: .milliseconds(20))
        #expect(await harness.listener.snapshot(session.id)?.session.isListening == true)
        await harness.clock.advance(by: 300)
        var last: WebhookCaptureUpdate?
        for await update in updates {
            last = update
        }
        guard case let .session(stopped) = last else {
            Issue.record("the stream should end with the stopped session")
            return
        }
        #expect(stopped.state == .stopped(.expired))
        #expect(await harness.listener.snapshot(session.id) == nil)
        #expect(await harness.server.testRoute(path: "alarm") == nil)
        #expect(await harness.server.state == .stopped)
    }

    @Test("A new subscriber gets the session, then the captures held, oldest first")
    func replay() async throws {
        let harness = ListenHarness()
        let session = await harness.listen()
        guard let port = await harness.port() else { return }
        _ = try await harness.post(port, "/hooks/alarm?n=1")
        _ = try await harness.post(port, "/hooks/alarm?n=2")
        _ = try await harness.captures(session, count: 2)
        let updates = await harness.listener.updates(session.id)
        await harness.listener.stop(session.id, reason: .byUser)
        var seen: [WebhookCaptureUpdate] = []
        for await update in updates {
            seen.append(update)
        }
        #expect(seen.count == 4)
        guard seen.count == 4, case let .capture(first) = seen[1], case let .capture(second) = seen[2],
              case let .session(stopped) = seen[3] else { return }
        #expect(first.query["n"] == "1")
        #expect(second.query["n"] == "2")
        #expect(stopped.state == .stopped(.byUser))
        await harness.server.stop()
    }

    // MARK: Collisions

    @Test("Listen refuses a path a real trigger of another Flow owns, naming that Flow; nothing is armed")
    func refusesATakenPath() async throws {
        let harness = ListenHarness()
        let owner = FlowID()
        try await harness.server.register(
            flowID: owner, actionID: ActionID(), slug: "x", flowSlug: "other", config: [
                "path": "alarm",
                "secret": "unifi",
            ]
        )
        let session = await harness.listen()
        #expect(session.state == .refused(.pathTaken(path: "alarm", flowID: owner, flowName: "Other Flow")))
        #expect(await harness.listener.snapshot(session.id) == nil)
        #expect(await harness.server.testRoute(path: "alarm") == nil)
        await harness.server.stop()
    }

    @Test("Listen refuses a path another Flow's session holds")
    func refusesAnotherSession() async {
        let harness = ListenHarness()
        _ = await harness.listen()
        let other = Action(slug: "hook2", type: .webhook, name: "H", config: ["path": "alarm", "secret": "unifi"])
        let session = await harness.listener.start(
            flowID: FlowID(), action: other, flowSlug: "b", credentialScope: nil
        )
        #expect(session.state == .refused(.pathTaken(path: "alarm", flowID: harness.flowID, flowName: "Other Flow")))
        await harness.server.stop()
    }

    @Test("An invalid config is refused with its issues")
    func refusesInvalidConfig() async {
        let harness = ListenHarness(config: ["secret": "unifi"])
        let session = await harness.listen()
        guard case let .refused(.invalidConfig(issues)) = session.state else {
            Issue.record("expected invalidConfig, got \(session.state)")
            return
        }
        #expect(!issues.isEmpty)
        #expect(await harness.server.state == .stopped)
    }

    @Test("A generated secret is created for the test route, named as register would")
    func generatedSecret() async throws {
        let harness = ListenHarness(secrets: [:], config: ["path": "alarm"])
        let session = await harness.listen()
        #expect(session.credentialName == "webhook.alarm.hook")
        #expect(session.secretIsGenerated)
        #expect(try await harness.secrets.secret(named: "webhook.alarm.hook")?.count == 43)
        await harness.server.stop()
    }

    @Test("Editing the path re-arms on the new path and keeps the list; a taken path stops the session")
    func rearm() async throws {
        let harness = ListenHarness()
        let session = await harness.listen()
        guard let port = await harness.port() else { return }
        _ = try await harness.post(port, "/hooks/alarm?secret=\(ListenHarness.secretValue)")
        _ = try await harness.captures(session, count: 1)
        var edited = harness.action
        edited.config["path"] = "alarm2"
        let moved = try #require(await harness.listener.update(session.id, action: edited, credentialScope: nil))
        #expect(moved.path == "alarm2")
        #expect(await harness.server.testRoute(path: "alarm") == nil)
        #expect(await harness.server.testRoute(path: "alarm2") != nil)
        _ = try await harness.post(port, "/hooks/alarm2?secret=\(ListenHarness.secretValue)")
        let held = try await harness.captures(session, count: 2)
        #expect(held.map(\.path) == ["/hooks/alarm2", "/hooks/alarm"])
        let owner = FlowID()
        try await harness.server.register(
            flowID: owner, actionID: ActionID(), slug: "x", flowSlug: "o", config: ["path": "taken", "secret": "unifi"]
        )
        edited.config["path"] = "taken"
        let stopped = await harness.listener.update(session.id, action: edited, credentialScope: nil)
        #expect(stopped?.state == .stopped(.problem(.pathTaken(path: "taken", flowID: owner, flowName: "Other Flow"))))
        #expect(await harness.server.testRoute(path: "alarm2") == nil)
        await harness.server.stop()
    }

    @Test("A real registration on the path wins over the test route; reconcile then stops another Flow's session")
    func realRegistrationWins() async throws {
        let harness = ListenHarness()
        let session = await harness.listen()
        let owner = FlowID()
        try await harness.server.register(
            flowID: owner, actionID: ActionID(), slug: "x", flowSlug: "o", config: ["path": "alarm", "secret": "unifi"]
        )
        guard case .live = await harness.server.match(path: "alarm") else {
            Issue.record("the real registration should own the path")
            return
        }
        await harness.listener.reconcile()
        #expect(await harness.listener.snapshot(session.id) == nil)
        #expect(await harness.server.testRoute(path: "alarm") == nil)
        await harness.server.stop()
    }

    // MARK: Masking

    @Test("Masking: Authorization keeps its scheme; cookies, the secret and sensitive names are hidden")
    func maskingRules() {
        let masker = WebhookCaptureMasker(credentialValues: [])
        #expect(masker.header("authorization", "Bearer abc.def") == "Bearer •••")
        #expect(masker.header("proxy-authorization", "Basic dXNlcjpwYXNz") == "Basic •••")
        #expect(masker.header("authorization", "opaque") == "•••")
        #expect(masker.header("cookie", "a=b") == "•••")
        #expect(masker.header("set-cookie", "a=b") == "•••")
        #expect(masker.header("x-sereno-secret", "s3cret") == "•••")
        for name in ["x-api-token", "x-client-secret", "x-password", "x-api-key", "api_key", "x-apikey"] {
            #expect(masker.header(name, "value") == "•••", "\(name)")
        }
        #expect(masker.header("content-type", "application/json") == "application/json")
        #expect(masker.query(["secret": "s", "access_token": "t", "site": "home"]) == [
            "secret": "•••", "access_token": "•••", "site": "home",
        ])
    }

    @Test("Masking: any header, query or body string containing a stored credential value of 8+ characters")
    func maskingCredentialValues() {
        let masker = WebhookCaptureMasker(credentialValues: ["unifi-shared-secret-1234", "short"])
        #expect(masker.header("x-forwarded", "pre-unifi-shared-secret-1234-post") == "pre-•••-post")
        #expect(masker.header("x-note", "short") == "short")
        #expect(masker.query(["sig": "unifi-shared-secret-1234"]) == ["sig": "•••"])
        let body: JSONValue = [
            "token_echo": "unifi-shared-secret-1234",
            "nested": [["v": "x unifi-shared-secret-1234 y"]],
            "id": "6f1e2a7b9c0d4e5f6f1e2a7b9c0d4e5f",
            "n": 3,
        ]
        #expect(masker.json(body) == [
            "token_echo": "•••",
            "nested": [["v": "x ••• y"]],
            "id": "6f1e2a7b9c0d4e5f6f1e2a7b9c0d4e5f",
            "n": 3,
        ])
        let event: JSONValue = [
            "method": "POST",
            "headers": ["authorization": "Bearer unifi-shared-secret-1234", "x-a": "unifi-shared-secret-1234"],
            "query": ["secret": "z", "k": "unifi-shared-secret-1234"],
            "body": "unifi-shared-secret-1234",
        ]
        #expect(masker.event(event) == [
            "method": "POST",
            "headers": ["authorization": "Bearer •••", "x-a": "•••"],
            "query": ["secret": "•••", "k": "•••"],
            "body": "•••",
        ])
    }

    @Test("A captured request has every stored credential value masked, end to end")
    func credentialValueMaskedEndToEnd() async throws {
        let harness = ListenHarness(secrets: ["unifi": ListenHarness.secretValue, "slack": "xoxb-123456789"])
        let session = await harness.listen()
        guard let port = await harness.port() else { return }
        _ = try await harness.post(
            port, "/hooks/alarm?secret=\(ListenHarness.secretValue)&echo=xoxb-123456789",
            headers: ["Authorization": "Bearer xoxb-123456789", "Content-Type": "application/json"],
            body: #"{"forward":"xoxb-123456789"}"#
        )
        let capture = try #require(try await harness.captures(session, count: 1).first)
        let rendered = String(describing: capture)
        #expect(!rendered.contains("xoxb-123456789"))
        #expect(!rendered.contains(ListenHarness.secretValue))
        #expect(capture.headers["authorization"] == "Bearer •••")
        #expect(capture.body == ["forward": "•••"])
        #expect(capture.event?["query"]?["echo"] == "•••")
        await harness.server.stop()
    }
}
