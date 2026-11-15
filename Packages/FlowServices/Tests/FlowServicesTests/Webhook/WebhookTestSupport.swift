// WebhookTestSupport — a WebhookServer on an ephemeral loopback port, a URLSession client and a raw TCP client
// (ADR 0026 §1: the listener is tested against a real loopback NWListener).

import FlowEngine
@testable import FlowServices
import Foundation
import Network
import Testing

/// Records every fire and answers with a scripted outcome.
actor FireRecorder {
    private(set) var fires: [WebhookFire] = []
    private let outcome: @Sendable (WebhookFire) async -> WebhookOutcome

    init(outcome: @escaping @Sendable (WebhookFire) async -> WebhookOutcome = { _ in .accepted(runID: "run-1") }) {
        self.outcome = outcome
    }

    func handle(_ fire: WebhookFire) async -> WebhookOutcome {
        fires.append(fire)
        return await outcome(fire)
    }
}

struct WebhookHarness {
    static let epoch = Date(timeIntervalSince1970: 1_790_000_000)

    let server: WebhookServer
    let clock: ManualClock
    let secrets: InMemorySecretStore
    let recorder: FireRecorder
    let flowID = FlowID()
    let actionID = ActionID()

    init(
        configuration: WebhookServerConfiguration = .init(port: 0),
        secrets: [String: String] = ["hook_secret": "s3cret"],
        outcome: @escaping @Sendable (WebhookFire) async -> WebhookOutcome = { _ in .accepted(runID: "run-1") },
        onCredentialUsed: (@Sendable (String) async -> Void)? = nil,
        limitsLoopback: Bool = false
    ) {
        clock = ManualClock(now: Self.epoch)
        self.secrets = InMemorySecretStore(secrets)
        let recorder = FireRecorder(outcome: outcome)
        self.recorder = recorder
        server = WebhookServer(
            secrets: self.secrets,
            clock: clock,
            configuration: configuration,
            onCredentialUsed: onCredentialUsed,
            limitsLoopback: limitsLoopback
        ) { fire in
            await recorder.handle(fire)
        }
    }

    /// Registers the trigger `garage.hook` and returns the bound port, or `nil` (recorded as a known issue) when
    /// the loopback listener cannot bind in this environment.
    func start(_ config: [String: JSONValue] = [
        "path": "deploy",
        "secret": "hook_secret",
    ]) async throws -> UInt16? {
        try await server.register(flowID: flowID, actionID: actionID, slug: "hook", flowSlug: "garage", config: config)
        return await Self.port(of: server)
    }

    static func port(of server: WebhookServer) async -> UInt16? {
        if case let .listening(port) = await server.state {
            return port
        }
        await withKnownIssue("loopback listener could not bind: \(server.state)") {
            Issue.record("listener unavailable")
        }
        return nil
    }
}

struct HTTPResult {
    var status: Int
    var response: HTTPURLResponse
    var body: Data

    var json: JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: body)
    }
}

enum WebhookClient {
    static let session = URLSession(configuration: .ephemeral)

    static func send(
        _ method: String = "POST",
        port: UInt16,
        path: String,
        headers: [String: String] = [:],
        body: Data? = nil
    ) async throws -> HTTPResult {
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)\(path)")))
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = Double(testWaitLimit.components.seconds) // fail instead of waiting 60 s
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (data, response) = try await session.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        return HTTPResult(status: http.statusCode, response: http, body: data)
    }

    /// Opens a raw TCP connection, sends `bytes` (if any) and reads until the server closes it; after `timeout`
    /// it records an issue and closes the connection itself, so a server that never closes fails the test. The
    /// default is twice `testWaitLimit` so a test's own clock wait gives up (and reports the sleepers) first.
    static func raw(
        port: UInt16,
        send bytes: Data?,
        timeout: Duration = testWaitLimit * 2,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> Data {
        let connection = try NWConnection(
            host: "127.0.0.1",
            port: #require(NWEndpoint.Port(rawValue: port)),
            using: .tcp
        )
        connection.start(queue: DispatchQueue(label: "webhook-test-client"))
        defer { connection.cancel() }
        let watchdog = Task {
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return false
            }
            connection.cancel()
            return true
        }
        defer { watchdog.cancel() }
        if let bytes {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                connection.send(content: bytes, completion: .contentProcessed { _ in continuation.resume() })
            }
        }
        var received = Data()
        while case let .data(chunk) = await connection.receiveChunk() {
            received.append(chunk)
        }
        watchdog.cancel()
        if await watchdog.value {
            let what = "the server to close the raw connection"
            Issue.record(
                "Gave up after \(timeout) waiting for \(what); received \(received.count) bytes",
                sourceLocation: sourceLocation
            )
        }
        return received
    }
}
