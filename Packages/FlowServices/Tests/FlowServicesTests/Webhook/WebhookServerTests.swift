// WebhookServerTests — the Webhook listener end to end over loopback (PRD §7.1 T3, ADR 0020, ADR 0026 §3).

import FlowEngine
@testable import FlowServices
import Foundation
import Testing

@Suite("WebhookServer over loopback (ADR 0026 §3)", .timeLimit(.minutes(1)))
struct WebhookServerTests {
    @Test("A POST with the secret header is 202 with run_id, and the handler gets the T3 event without the secret")
    func acceptedWithHeader() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let result = try await WebhookClient.send(
            port: port,
            path: "/hooks/deploy?env=prod&env=staging",
            headers: ["X-Sereno-Secret": "s3cret", "Content-Type": "application/json", "X-Custom": "yes"],
            body: Data("{\"ref\":\"main\",\"n\":2}".utf8)
        )
        #expect(result.status == 202)
        #expect(result.json == ["run_id": "run-1"])
        #expect(result.response.value(forHTTPHeaderField: "Connection") == "close")
        let fire = try #require(await harness.recorder.fires.first)
        #expect(fire.flowID == harness.flowID)
        #expect(fire.actionID == harness.actionID)
        #expect(fire.slug == "hook")
        #expect(fire.respondWith == .immediately)
        #expect(fire.event["method"] == "POST")
        #expect(fire.event["path"] == "/hooks/deploy")
        #expect(fire.event["query"] == ["env": "staging"])
        #expect(fire.event["body"] == ["ref": "main", "n": 2])
        #expect(fire.event["received_at"] == "2026-09-21T14:13:20Z")
        let headers = try #require(fire.event["headers"]?.objectValue)
        #expect(headers["x-custom"] == "yes")
        #expect(headers["x-sereno-secret"] == nil)
        #expect(headers.keys.allSatisfy { $0 == $0.lowercased() })
        await harness.server.stop()
    }

    @Test("?secret= authenticates and is removed from the emitted query; a text body stays a string")
    func acceptedWithQuery() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start(["path": "deploy", "secret": "hook_secret", "methods": ["PUT"]])
        else { return }
        let result = try await WebhookClient.send(
            "PUT",
            port: port,
            path: "/hooks/deploy?secret=s3cret&a=1",
            headers: ["Content-Type": "text/plain"],
            body: Data("{\"not\":\"parsed\"}".utf8)
        )
        #expect(result.status == 202)
        let fire = try #require(await harness.recorder.fires.first)
        #expect(fire.event["query"] == ["a": "1"])
        #expect(fire.event["body"] == "{\"not\":\"parsed\"}")
        await harness.server.stop()
    }

    @Test("A missing or wrong secret is a 401 problem; unknown paths are the same 401")
    func unauthorizedAndNotFound() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let missing = try await WebhookClient.send(port: port, path: "/hooks/deploy")
        #expect(missing.status == 401)
        #expect(missing.json == ["type": "about:blank", "title": "Unauthorized", "status": 401])
        let wrong = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3creT")
        #expect(wrong.status == 401)
        let wrongHeader = try await WebhookClient.send(
            port: port,
            path: "/hooks/deploy?secret=s3cret",
            headers: ["X-Sereno-Secret": "nope"]
        )
        #expect(wrongHeader.status == 401)
        #expect(try await WebhookClient.send(port: port, path: "/hooks/other").status == 401)
        #expect(try await WebhookClient.send(port: port, path: "/deploy?secret=s3cret").status == 401)
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("onCredentialUsed fires only after the secret check passes, with the credential name")
    func reportsTheCredentialOnlyWhenTheSecretMatches() async throws {
        let recorder = CredentialUseRecorder()
        let harness = WebhookHarness(onCredentialUsed: { await recorder.record($0) })
        guard let port = try await harness.start() else { return }
        _ = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=wrong")
        _ = try await WebhookClient.send(port: port, path: "/hooks/deploy")
        #expect(await recorder.names.isEmpty)
        let ok = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret")
        #expect(ok.status == 202)
        #expect(await recorder.names == ["hook_secret"])
        await harness.server.stop()
    }

    @Test("A method outside `methods` is 405 with Allow, but only once the secret is right")
    func methodNotAllowed() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start([
            "path": "deploy",
            "secret": "hook_secret",
            "methods": ["POST", "GET"],
        ])
        else { return }
        let unauthenticated = try await WebhookClient.send("DELETE", port: port, path: "/hooks/deploy")
        #expect(unauthenticated.status == 401)
        #expect(unauthenticated.response.value(forHTTPHeaderField: "Allow") == nil)
        let result = try await WebhookClient.send("DELETE", port: port, path: "/hooks/deploy?secret=s3cret")
        #expect(result.status == 405)
        #expect(result.response.value(forHTTPHeaderField: "Allow") == "POST, GET")
        #expect(await harness.recorder.fires.isEmpty)
        let get = try await WebhookClient.send("GET", port: port, path: "/hooks/deploy?secret=s3cret")
        #expect(get.status == 202)
        await harness.server.stop()
    }

    @Test("Invalid JSON with application/json is 400")
    func invalidJSON() async throws {
        let harness = WebhookHarness()
        guard let port = try await harness.start() else { return }
        let result = try await WebhookClient.send(
            port: port,
            path: "/hooks/deploy?secret=s3cret",
            headers: ["Content-Type": "application/json"],
            body: Data("{".utf8)
        )
        #expect(result.status == 400)
        #expect(await harness.recorder.fires.isEmpty)
        await harness.server.stop()
    }

    @Test("wait for flow result answers 200 with the handler's value, {} for nil, and 500 for a failure")
    func waitForResult() async throws {
        let harness = WebhookHarness { fire in
            switch fire.event["query"]?["case"]?.stringValue {
            case "nil": .result(nil)
            case "fail": .failed("flow disabled")
            default: .result(["ok": true, "echo": fire.event["body"] ?? .null])
            }
        }
        guard let port = try await harness.start([
            "path": "deploy",
            "secret": "hook_secret",
            "respond_with": "wait for flow result",
        ]) else { return }
        let value = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret", body: Data("hi".utf8))
        #expect(value.status == 200)
        #expect(value.json == ["ok": true, "echo": "hi"])
        #expect(await harness.recorder.fires.first?.respondWith == .waitForResult)
        let empty = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret&case=nil")
        #expect(empty.status == 200)
        #expect(empty.json == [:])
        let failed = try await WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret&case=fail")
        #expect(failed.status == 500)
        #expect(failed.json == [
            "type": "about:blank", "title": "Internal Server Error", "status": 500, "detail": "flow disabled",
        ])
        #expect(failed.response.value(forHTTPHeaderField: "Content-Type") == "application/problem+json")
        await harness.server.stop()
    }

    @Test("wait for flow result answers 504 when the handler outlasts waitTimeout on the injected clock")
    func waitTimeout() async throws {
        let harness = WebhookHarness { _ in
            try? await Task.sleep(for: .seconds(30))
            return .result(nil)
        }
        guard let port = try await harness.start([
            "path": "deploy",
            "secret": "hook_secret",
            "respond_with": "wait for flow result",
        ]) else { return }
        async let result = WebhookClient.send(port: port, path: "/hooks/deploy?secret=s3cret")
        await waitForSleeper(on: harness.clock, deadline: WebhookHarness.epoch.addingTimeInterval(30))
        await harness.clock.advance(by: 30)
        let response = try await result
        #expect(response.status == 504)
        #expect(response.json == [
            "type": "about:blank", "title": "Gateway Timeout", "status": 504,
            "detail": "The Flow did not finish within 30 seconds.",
        ])
        await harness.server.stop()
    }

    @Test("The listener starts on the first registration and stops on the last removal")
    func lazyLifecycle() async throws {
        let harness = WebhookHarness()
        #expect(await harness.server.state == .stopped)
        guard try await harness.start() != nil else { return }
        let other = ActionID()
        try await harness.server.register(
            flowID: harness.flowID,
            actionID: other,
            slug: "second",
            flowSlug: "garage",
            config: ["path": "second/hook"]
        )
        #expect(await harness.server.registrations.map(\.path) == ["deploy", "second/hook"])
        await harness.server.unregister(actionID: harness.actionID)
        #expect(await harness.server.registrations.map(\.actionID) == [other])
        guard case .listening = await harness.server.state else {
            Issue.record("expected listening")
            return
        }
        await harness.server.unregister(actionID: other)
        #expect(await harness.server.state == .stopped)
        #expect(await harness.server.registrations.isEmpty)
    }

    @Test("start is idempotent: a second start leaves the one listener up and the state listening")
    func startTwice() async {
        let harness = WebhookHarness(configuration: .init(port: 0, alwaysOn: true))
        await harness.server.start()
        guard let port = await WebhookHarness.port(of: harness.server) else { return }
        await harness.server.start()
        await harness.server.start()
        #expect(await harness.server.state == .listening(port: port))
        #expect(await harness.server.state.label == "listening on port \(port)")
        await harness.server.stop()
    }

    @Test("stop then start on a fixed port never fails with address in use")
    func restartOnTheSamePort() async throws {
        let probe = WebhookHarness(configuration: .init(port: 0, alwaysOn: true))
        await probe.server.start()
        guard let port = await WebhookHarness.port(of: probe.server) else { return }
        await probe.server.stop()
        try await Task.sleep(for: .milliseconds(300)) // the probe is another server: let the port free up
        let harness = WebhookHarness(configuration: .init(port: port, alwaysOn: true))
        for _ in 0 ..< 10 {
            await harness.server.start()
            #expect(await harness.server.state == .listening(port: port))
            await harness.server.stop()
        }
    }

    @Test("alwaysOn keeps the listener up with no registration")
    func alwaysOn() async throws {
        let harness = WebhookHarness(configuration: .init(port: 0, alwaysOn: true))
        await harness.server.start()
        guard let port = await WebhookHarness.port(of: harness.server) else { return }
        #expect(try await WebhookClient.send(port: port, path: "/hooks/none").status == 401)
        _ = try await harness.start()
        await harness.server.unregister(actionID: harness.actionID)
        #expect(await harness.server.state == .listening(port: port))
        await harness.server.start()
        await harness.server.stop()
        #expect(await harness.server.state == .stopped)
    }

    @Test("A trigger without `secret` gets a generated credential webhook.<flow>.<action>, reused on re-registration")
    func generatedSecret() async throws {
        let harness = WebhookHarness(secrets: [:])
        let config: [String: JSONValue] = ["path": "deploy"]
        let name = try await harness.server.register(
            flowID: harness.flowID,
            actionID: harness.actionID,
            slug: "hook",
            flowSlug: "garage",
            config: config
        )
        #expect(name == "webhook.garage.hook")
        let secret = try #require(try await harness.secrets.secret(named: name))
        #expect(secret.count == 43)
        try await harness.server.register(
            flowID: harness.flowID,
            actionID: harness.actionID,
            slug: "hook",
            flowSlug: "garage",
            config: config
        )
        #expect(try await harness.secrets.secret(named: name) == secret)
        #expect(await harness.server.registrations.first?.credentialName == name)
        guard let port = await WebhookHarness.port(of: harness.server) else { return }
        let result = try await WebhookClient.send(
            port: port,
            path: "/hooks/deploy",
            headers: ["X-Sereno-Secret": secret]
        )
        #expect(result.status == 202)
        await harness.server.stop()
    }

    @Test("Registration rejects an invalid config and a path another trigger owns, naming both")
    func registrationErrors() async throws {
        let harness = WebhookHarness()
        await #expect(throws: WebhookRegistrationError.self) {
            try await harness.server.register(
                flowID: harness.flowID,
                actionID: harness.actionID,
                slug: "hook",
                flowSlug: "garage",
                config: ["path": "bad path!"]
            )
        }
        guard try await harness.start() != nil else { return }
        await #expect(throws: WebhookRegistrationError.duplicatePath(
            path: "deploy",
            existing: "garage.hook",
            new: "lights.other"
        )) {
            try await harness.server.register(
                flowID: FlowID(),
                actionID: ActionID(),
                slug: "other",
                flowSlug: "lights",
                config: ["path": "deploy"]
            )
        }
        await harness.server.stop()
    }
}
