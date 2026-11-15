// HTTPTestSupport — inputs, scripted answers and assertions shared by the HTTP Request tests (PRD §7.2 A1).

import FlowEngine
import FlowServices
import Foundation
import Testing

enum HTTPFixture {
    static let secret = "sk-live-TOPSECRET-42"
    static let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    /// The `credentials` root a run gives these tests: one run nonce, the two credentials `executor` stores.
    static let credentials: JSONValue = {
        let nonce = CredentialPlaceholder.makeNonce()
        return [
            "token": CredentialPlaceholder.placeholder(for: "token", nonce: nonce),
            "api.key": CredentialPlaceholder.placeholder(for: "api.key", nonce: nonce),
        ]
    }()

    /// The trusted placeholder for `name` in `credentials`.
    static func placeholder(_ name: String) -> String {
        credentials[name]?.stringValue ?? ""
    }

    /// An HTTP Request input; `context` gets the run's `credentials` root unless it brings its own.
    static func input(
        _ config: [String: JSONValue],
        context: [String: JSONValue] = [:],
        timeout: Double? = nil
    ) -> ExecutionInput {
        var context = context
        if context["credentials"] == nil {
            context["credentials"] = credentials
        }
        var config = config
        if let timeout {
            config["timeout_seconds"] = .number(timeout)
        }
        let action = Action(slug: "fetch", type: .httpRequest, name: "Fetch", config: config)
        let flow = Flow(slug: "unit", name: "Unit", actions: [action])
        let run = Run(flowID: flow.id, flowVersion: 1, startedAt: t0)
        return ExecutionInput(flow: flow, action: action, event: .null, context: context, run: run, attempt: 1)
    }

    static func ok(
        status: Int = 200,
        headers: [String: String] = ["Content-Type": "application/json"],
        body: String = #"{"ok":true}"#
    ) -> ScriptedTransport.Answer {
        .response(HTTPTransportResponse(status: status, headers: headers, body: Data(body.utf8), duration: 0.0123))
    }

    /// A transport answering `answer` for `method url`, and an executor over it with the `token` credential.
    static func executor(
        _ method: String = "GET",
        _ url: String,
        answer: ScriptedTransport.Answer = ok()
    ) -> (HTTPRequestExecutor, ScriptedTransport) {
        let transport = ScriptedTransport([.init(method: method, url: url): answer])
        let secrets = InMemorySecretStore(["token": secret, "api.key": "k-2"])
        return (HTTPRequestExecutor(transport: transport, secrets: secrets), transport)
    }

    /// Runs `input` expecting an `ActionError` with `code`; asserts the secret is not in its message.
    @discardableResult
    static func expectError(
        _ code: String,
        _ executor: HTTPRequestExecutor,
        _ input: ExecutionInput,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async -> ActionError? {
        do {
            let result = try await executor.execute(input)
            Issue.record("expected \(code), got \(result.output)", sourceLocation: sourceLocation)
            return nil
        } catch let error as ActionError {
            #expect(error.code == code, sourceLocation: sourceLocation)
            #expect(!error.message.contains(secret), sourceLocation: sourceLocation)
            return error
        } catch {
            Issue.record("expected ActionError \(code), got \(error)", sourceLocation: sourceLocation)
            return nil
        }
    }
}

extension URLRequest {
    var bodyText: String? {
        httpBody.flatMap { String(bytes: $0, encoding: .utf8) }
    }
}

/// Records every request, whatever its URL, and answers `200`.
actor RecordingTransport: HTTPTransport {
    private(set) var requests: [URLRequest] = []

    func perform(_ request: URLRequest, options _: HTTPTransportOptions) async throws -> HTTPTransportResponse {
        requests.append(request)
        return HTTPTransportResponse(status: 200, headers: [:], body: Data(), duration: 0)
    }
}

/// Collects the credential names an `onCredentialUsed` hook reports.
actor CredentialUseRecorder {
    private(set) var names: [String] = []

    func record(_ name: String) {
        names.append(name)
    }
}
