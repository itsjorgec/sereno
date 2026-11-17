// MCPRequestChecksTests — ADR 0039 §2 without a socket: each request check in order with its status, the JSON-RPC
// envelope, and the five methods (`initialize`, `notifications/initialized`, `ping`, `tools/list`, `tools/call`).

import FlowEngine
@testable import FlowServices
import Foundation
import Testing

@Suite("MCP request checks and protocol (ADR 0039 §2)", .timeLimit(.minutes(1)))
struct MCPRequestChecksTests {
    private func respond(_ request: HTTPRequest, token: String? = MCPTest.token) async -> MCPTransportOutcome {
        await MCPTransport.respond(to: request, port: 8643, token: token, protocol: MCPTest.stubProtocol())
    }

    private func status(_ request: HTTPRequest, token: String? = MCPTest.token) async -> Int {
        await respond(request, token: token).response.status.code
    }

    // MARK: 1. Host

    @Test("a well-formed request passes every check")
    func goodRequest() async {
        let outcome = await respond(MCPTest.request())
        #expect(outcome.response.status.code == 200)
        #expect(!outcome.refused)
        #expect(MCPTest.json(outcome.response) == ["jsonrpc": "2.0", "id": 1, "result": [:]])
    }

    @Test("Host must be 127.0.0.1 or localhost with the bound port, else 403")
    func hostCheck() async {
        #expect(await status(MCPTest.request(headers: ["Host": "localhost:8643"])) == 200)
        #expect(await status(MCPTest.request(headers: ["Host": "LOCALHOST:8643"])) == 200)
        #expect(await status(MCPTest.request(headers: ["Host": "evil.example:8643"])) == 403)
        #expect(await status(MCPTest.request(headers: ["Host": "127.0.0.1:8642"])) == 403)
        #expect(await status(MCPTest.request(headers: ["Host": "127.0.0.1"])) == 403)
        #expect(await status(MCPTest.request(omit: ["host"])) == 403)
        #expect(await respond(MCPTest.request(headers: ["Host": "evil.example:8643"])).refused)
    }

    // MARK: 2. Origin

    @Test("any Origin header, whatever its value, is 403")
    func originCheck() async {
        for origin in ["http://127.0.0.1:8643", "null", "https://claude.ai", ""] {
            #expect(await status(MCPTest.request(headers: ["Origin": origin])) == 403)
        }
    }

    @Test("Host and Origin are checked before the token: a page without the token still sees 403")
    func originBeforeToken() async {
        #expect(await status(MCPTest.request(token: nil, headers: ["Origin": "https://evil.example"])) == 403)
    }

    // MARK: 3. Token

    @Test("a missing token is 401 with WWW-Authenticate: Bearer and an empty body")
    func missingToken() async {
        let response = await respond(MCPTest.request(token: nil)).response
        #expect(response.status.code == 401)
        #expect(response.headers.contains { $0.name == "WWW-Authenticate" && $0.value == "Bearer" })
        #expect(response.body.isEmpty)
    }

    @Test("a wrong, near-miss, prefix or non-Bearer token is 401")
    func wrongTokens() async {
        let token = MCPTest.token
        let nearMiss = String(token.dropLast()) + "w"
        for supplied in ["nope", nearMiss, String(token.dropLast()), token + "x", " " + token] {
            #expect(await status(MCPTest.request(token: supplied)) == 401)
        }
        #expect(await status(MCPTest.request(token: nil, headers: ["Authorization": "Basic \(token)"])) == 401)
        #expect(await status(MCPTest.request(token: nil, headers: ["Authorization": token])) == 401)
        #expect(await status(MCPTest.request(token: nil, headers: ["Authorization": "bearer \(token)"])) == 200)
    }

    @Test("with no token in memory every request is 401, an empty Bearer included")
    func noTokenInMemory() async {
        #expect(await status(MCPTest.request(), token: nil) == 401)
        #expect(await status(MCPTest.request(token: ""), token: nil) == 401)
    }

    @Test("the token is checked before routing: an unknown path or method without it is 401, not 404 or 405")
    func tokenBeforeRouting() async {
        #expect(await status(MCPTest.request(target: "/other", token: nil)) == 401)
        #expect(await status(MCPTest.request(method: "GET", token: nil)) == 401)
    }

    @Test("the constant-time compare: equal, different, different length")
    func constantTimeCompare() {
        #expect(MCPToken.matches("abc", "abc"))
        #expect(!MCPToken.matches("abd", "abc"))
        #expect(!MCPToken.matches("ab", "abc"))
        #expect(!MCPToken.matches("abcd", "abc"))
        #expect(!MCPToken.matches("", "abc"))
    }

    // MARK: 4. Method, path, content type

    @Test("GET and DELETE on /mcp are 405 with Allow: POST")
    func methodNotAllowed() async {
        for method in ["GET", "DELETE", "PUT"] {
            let response = await respond(MCPTest.request(nil, method: method)).response
            #expect(response.status.code == 405)
            #expect(response.headers.contains { $0.name == "Allow" && $0.value == "POST" })
        }
    }

    @Test("another path, or /mcp with a query, is 404")
    func notFound() async {
        #expect(await status(MCPTest.request(target: "/other")) == 404)
        #expect(await status(MCPTest.request(target: "/mcp/")) == 404)
        #expect(await status(MCPTest.request(target: "/mcp?x=1")) == 404)
        #expect(await status(MCPTest.request(target: "/hooks/deploy")) == 404)
    }

    @Test("a body that is not application/json is 415; parameters are allowed")
    func contentType() async {
        #expect(await status(MCPTest.request(headers: ["Content-Type": "text/plain"])) == 415)
        #expect(await status(MCPTest.request(headers: ["Content-Type": "application/x-www-form-urlencoded"])) == 415)
        #expect(await status(MCPTest.request(omit: ["content-type"])) == 415)
        #expect(await status(MCPTest.request(headers: ["Content-Type": "application/json; charset=utf-8"])) == 200)
        #expect(await status(MCPTest.request(headers: ["Content-Type": "Application/JSON"])) == 200)
    }

    // MARK: 5. Protocol version header

    @Test("an unsupported MCP-Protocol-Version is 400 with an empty body; the three revisions pass")
    func protocolVersionHeader() async {
        let refused = await respond(MCPTest.request(headers: ["MCP-Protocol-Version": "2026-07-28"])).response
        #expect(refused.status.code == 400)
        #expect(refused.body.isEmpty)
        #expect(await status(MCPTest.request(headers: ["MCP-Protocol-Version": "1999-01-01"])) == 400)
        for version in MCPProtocol.supportedVersions {
            #expect(await status(MCPTest.request(headers: ["MCP-Protocol-Version": version])) == 200)
        }
        #expect(await status(MCPTest.request(omit: ["mcp-protocol-version"])) == 200)
        #expect(MCPProtocol.defaultHeaderVersion == "2025-03-26")
    }

    @Test("an Mcp-Session-Id is ignored and none is ever minted")
    func sessionIDIgnored() async {
        let response = await respond(MCPTest.request(headers: ["Mcp-Session-Id": "abc"])).response
        #expect(response.status.code == 200)
        #expect(!response.headers.contains { $0.name.lowercased() == "mcp-session-id" })
    }

    // MARK: 6. JSON-RPC envelope

    @Test("a body that is not JSON is 400 with -32700 and id null")
    func parseError() async {
        var request = MCPTest.request(nil)
        request.body = Data("{nope".utf8)
        let response = await respond(request).response
        #expect(response.status.code == 400)
        let body = MCPTest.json(response)
        #expect(body?["error"]?["code"] == -32700)
        #expect(body?["id"] == .null)
    }

    @Test("a batch, a non-object or a wrong jsonrpc is 400 with -32600")
    func invalidRequests() async {
        let bodies: [JSONValue] = [
            [["jsonrpc": "2.0", "id": 1, "method": "ping"]],
            "ping",
            ["jsonrpc": "1.0", "id": 1, "method": "ping"],
            ["id": 1, "method": "ping"],
            ["jsonrpc": "2.0", "id": 1, "method": 7],
            ["jsonrpc": "2.0", "id": ["x": 1], "method": "ping"],
            ["jsonrpc": "2.0", "id": 1],
        ]
        for body in bodies {
            let response = await respond(MCPTest.request(body)).response
            #expect(response.status.code == 400, "\(body)")
            #expect(MCPTest.json(response)?["error"]?["code"] == -32600, "\(body)")
            #expect(MCPTest.json(response)?["id"] == .null)
        }
    }

    @Test("a notification is 202 with no body, whatever its method; a client response is 202 too")
    func notifications() async {
        for body: JSONValue in [
            ["jsonrpc": "2.0", "method": "notifications/initialized"],
            ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 1]],
            ["jsonrpc": "2.0", "method": "no/such/thing"],
            ["jsonrpc": "2.0", "id": 9, "result": [:]],
        ] {
            let response = await respond(MCPTest.request(body)).response
            #expect(response.status.code == 202)
            #expect(response.body.isEmpty)
        }
    }

    @Test("an unknown method is -32601 with status 200 and the request's id")
    func unknownMethod() async {
        let response = await respond(MCPTest.request(["jsonrpc": "2.0", "id": "a-1", "method": "resources/list"]))
            .response
        #expect(response.status.code == 200)
        let body = MCPTest.json(response)
        #expect(body?["error"]?["code"] == -32601)
        #expect(body?["id"] == "a-1")
    }

    // MARK: Methods

    @Test("initialize echoes a supported revision and answers 2025-11-25 otherwise")
    func initializeVersions() async throws {
        let mcp = MCPTest.stubProtocol()
        for version in MCPProtocol.supportedVersions {
            let result = await mcp.handle(method: "initialize", params: ["protocolVersion": .string(version)])
            #expect(try result.get()["protocolVersion"] == .string(version))
        }
        for params: JSONValue? in [["protocolVersion": "2026-07-28"], ["protocolVersion": 3], [:], nil] {
            let result = await mcp.handle(method: "initialize", params: params)
            #expect(try result.get()["protocolVersion"] == "2025-11-25")
        }
    }

    @Test("initialize: tools capability without listChanged, serverInfo, one paragraph of instructions")
    func initializeShape() async throws {
        let result = try await MCPTest.stubProtocol().handle(method: "initialize", params: [:]).get()
        #expect(result["capabilities"] == ["tools": [:]])
        #expect(result["serverInfo"] == ["name": "sereno", "version": "test"])
        let instructions = try #require(result["instructions"]?.stringValue)
        #expect(!instructions.contains("\n"))
        for phrase in ["cannot run, enable, disable or delete", "disabled", "credential value"] {
            #expect(instructions.contains(phrase))
        }
    }

    @Test("ping answers {}")
    func ping() async throws {
        #expect(try await MCPTest.stubProtocol().handle(method: "ping", params: nil).get() == [:])
    }

    @Test("tools/call: a missing name, an unknown tool or non-object arguments are -32602")
    func toolsCallProtocolErrors() async {
        let mcp = MCPTest.stubProtocol()
        let cases: [JSONValue?] = [nil, [:], ["name": 4], ["name": "run_flow"], ["name": "echo", "arguments": [1]]]
        for params in cases {
            let result = await mcp.handle(method: "tools/call", params: params)
            guard case let .failure(error) = result else {
                Issue.record("expected -32602 for \(String(describing: params))")
                continue
            }
            #expect(error.code == -32602)
        }
    }

    @Test("tools/call: a tool failure and an unknown argument are isError results, never JSON-RPC errors")
    func toolFailuresAreResults() async throws {
        let mcp = MCPTest.stubProtocol()
        let failed = try await mcp.handle(method: "tools/call", params: ["name": "echo", "arguments": ["fail": true]])
            .get()
        #expect(failed["isError"] == true)
        #expect(failed["content"]?[0]?["text"] == "asked to fail")
        let unknown = try await mcp.handle(method: "tools/call", params: ["name": "echo", "arguments": ["x": 1]]).get()
        #expect(unknown["isError"] == true)
        #expect(unknown["content"]?[0]?["text"]?.stringValue?.contains("Unknown argument \"x\"") == true)
    }

    @Test("tools/call: structuredContent plus one text entry with the same JSON, compact")
    func toolResultShape() async throws {
        let result = try await MCPTest.stubProtocol()
            .handle(method: "tools/call", params: ["name": "echo", "arguments": ["text": "hi"]]).get()
        #expect(result["isError"] == false)
        #expect(result["structuredContent"] == ["text": "hi"])
        #expect(result["content"] == [["type": "text", "text": "{\"text\":\"hi\"}"]])
    }

    @Test("tools/call reports the call (tool, outcome, duration) and nothing of its arguments")
    func toolCallRecord() async {
        let records = LineLog()
        _ = await MCPTest.stubProtocol().handle(
            method: "tools/call", params: ["name": "echo", "arguments": ["text": "secret-ish"]],
            onToolCall: { records.append("\($0.tool) \($0.isError) \($0.milliseconds >= 0)") }
        )
        #expect(records.all == ["echo false true"])
    }
}
