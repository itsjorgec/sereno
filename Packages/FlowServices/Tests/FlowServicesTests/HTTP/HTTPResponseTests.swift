// HTTPResponseTests — the emitted event, `fail_on_status` and transport error mapping of A1 HTTP Request
// (PRD §7.2 A1, ADR 0026 §2).

import FlowEngine
import FlowServices
import Foundation
import Testing

@Suite("HTTP Request response (PRD §7.2 A1, ADR 0026 §2)")
struct HTTPResponseTests {
    private func run(
        _ answer: ScriptedTransport.Answer,
        config: [String: JSONValue] = [:]
    ) async throws -> JSONValue {
        let (executor, _) = HTTPFixture.executor("GET", "https://h.test/x", answer: answer)
        let merged = config.merging(["url": "https://h.test/x"]) { current, _ in current }
        return try await executor.execute(HTTPFixture.input(merged)).output
    }

    @Test("The event is { status, headers as received, parsed JSON body, duration_ms }")
    func jsonEvent() async throws {
        let output = try await run(HTTPFixture.ok(
            headers: ["Content-Type": "application/json; charset=utf-8", "X-Request-ID": "r1"],
            body: #"{"temp":21.5,"list":[1,"a"]}"#
        ))
        #expect(output == [
            "status": 200,
            "headers": ["Content-Type": "application/json; charset=utf-8", "X-Request-ID": "r1"],
            "body": ["temp": 21.5, "list": [1, "a"]],
            "duration_ms": 12,
        ])
    }

    @Test("+json types parse; other types, and JSON that does not parse, stay text")
    func bodyKinds() async throws {
        let problem = try await run(HTTPFixture.ok(
            headers: ["content-type": "Application/Problem+JSON"],
            body: #"{"a":1}"#
        ))
        #expect(problem["body"] == ["a": 1])
        let text = try await run(HTTPFixture.ok(headers: ["Content-Type": "text/plain"], body: #"{"a":1}"#))
        #expect(text["body"] == #"{"a":1}"#)
        let broken = try await run(HTTPFixture.ok(body: "{nope"))
        #expect(broken["body"] == "{nope")
        let untyped = try await run(HTTPFixture.ok(headers: [:], body: "hi"))
        #expect(untyped["body"] == "hi")
        let latin1 = try await run(.response(HTTPTransportResponse(
            status: 200,
            headers: ["Content-Type": "text/plain"],
            body: Data([0x63, 0x61, 0x66, 0xE9]),
            duration: 0
        )))
        #expect(latin1["body"] == "café")
    }

    @Test("An empty body is the empty string, even for JSON")
    func emptyBody() async throws {
        let output = try await run(HTTPFixture.ok(status: 204, body: ""))
        #expect(output["body"] == "")
        #expect(output["status"] == 204)
    }

    @Test("Non-2xx is not an error without fail_on_status")
    func nonSuccessIsData() async throws {
        let output = try await run(HTTPFixture.ok(status: 503, body: "down"))
        #expect(output["status"] == 503)
    }

    @Test("fail_on_status matching the status is http_status without the body; a miss emits normally")
    func failOnStatus() async throws {
        let (executor, _) = HTTPFixture.executor(
            "GET",
            "https://h.test/x",
            answer: HTTPFixture.ok(status: 404, body: "secret-body \(HTTPFixture.secret)")
        )
        for rule in ["4xx,5xx", "404", " 500 , 4xx "] {
            let error = await HTTPFixture.expectError(
                "http_status",
                executor,
                HTTPFixture.input(["url": "https://h.test/x", "fail_on_status": .string(rule)])
            )
            #expect(error?.message == "HTTP 404")
        }
        let miss = try await executor.execute(HTTPFixture.input([
            "url": "https://h.test/x",
            "fail_on_status": "5xx,403",
        ]))
        #expect(miss.output["status"] == 404)
    }

    @Test(
        "Transport failures map to action error codes",
        arguments: [
            (HTTPTransportError.timeout, "timeout"),
            (.responseTooLarge(bytes: 11_000_000), "response_too_large"),
            (.tls("bad certificate"), "tls_error"),
            (.connection("refused"), "connection_failed"),
        ]
    )
    func transportErrors(_ failure: HTTPTransportError, _ code: String) async {
        let (executor, _) = HTTPFixture.executor("GET", "https://h.test/x", answer: .failure(failure))
        let error = await HTTPFixture.expectError(
            code,
            executor,
            HTTPFixture.input(["url": "https://h.test/x", "headers": ["Authorization": "$credential:token"]])
        )
        #expect(error?.message.isEmpty == false)
    }
}
