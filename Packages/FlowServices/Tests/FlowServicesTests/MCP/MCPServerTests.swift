// MCPServerTests — the MCP listener on a real loopback socket (port 0), as the webhook tests do (ADR 0039 test plan):
// the checks over the wire, rotation on an open server, the connection cap, the body cap, the read timeout, stop,
// and the console lines.

import FlowEngine
@testable import FlowServices
import Foundation
import Network
import Testing

@Suite("MCP server over loopback (ADR 0039 §1, §2, §5)", .timeLimit(.minutes(1)))
struct MCPServerTests {
    @Test("POST /mcp ping answers 200 with a JSON-RPC result")
    func ping() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        let reply = try await MCPClient.post(port: port, ["jsonrpc": "2.0", "id": 7, "method": "ping"])
        #expect(reply.status == 200)
        #expect(reply.json == ["jsonrpc": "2.0", "id": 7, "result": [:]])
        #expect(reply.response.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("application/json") == true)
        await harness.server.stop()
    }

    @Test("initialize then tools/list over the wire")
    func handshake() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        let initialize = try await MCPClient.post(port: port, [
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": [
                "protocolVersion": "2025-06-18",
                "capabilities": [:],
                "clientInfo": ["name": "t", "version": "1"],
            ],
        ])
        #expect(initialize.json?["result"]?["protocolVersion"] == "2025-06-18")
        let initialized = try await MCPClient.post(
            port: port, ["jsonrpc": "2.0", "method": "notifications/initialized"],
            headers: ["MCP-Protocol-Version": "2025-06-18"]
        )
        #expect(initialized.status == 202)
        #expect(initialized.body.isEmpty)
        let list = try await MCPClient.post(
            port: port, ["jsonrpc": "2.0", "id": 2, "method": "tools/list"],
            headers: ["MCP-Protocol-Version": "2025-06-18"]
        )
        #expect(list.json?["result"]?["tools"]?[0]?["name"] == "echo")
        await harness.server.stop()
    }

    @Test("a missing or wrong token is 401 with WWW-Authenticate over the wire, logged as refused")
    func unauthorized() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        let missing = try await MCPClient.post(port: port, ["jsonrpc": "2.0", "id": 1, "method": "ping"], token: nil)
        #expect(missing.status == 401)
        #expect(missing.response.value(forHTTPHeaderField: "WWW-Authenticate") == "Bearer")
        #expect(missing.body.isEmpty)
        let wrong = try await MCPClient.post(port: port, ["jsonrpc": "2.0", "id": 1, "method": "ping"], token: "nope")
        #expect(wrong.status == 401)
        #expect(harness.lines.all.filter { $0 == "mcp: refused 401" }.count == 2)
        await harness.server.stop()
    }

    @Test("a foreign Host or any Origin is 403 over the wire")
    func hostAndOrigin() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        let body = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}"
        let common = [
            "Content-Type: application/json", "Authorization: Bearer \(MCPTest.token)",
            "Content-Length: \(body.utf8.count)",
        ]
        let rebinding = try await MCPClient.raw(
            port: port, head: ["POST /mcp HTTP/1.1", "Host: evil.example:\(port)"] + common, body: body
        )
        #expect(rebinding.hasPrefix("HTTP/1.1 403 "))
        let browser = try await MCPClient.raw(
            port: port,
            head: ["POST /mcp HTTP/1.1", "Host: 127.0.0.1:\(port)", "Origin: http://127.0.0.1:\(port)"] + common,
            body: body
        )
        #expect(browser.hasPrefix("HTTP/1.1 403 "))
        let fine = try await MCPClient.raw(
            port: port,
            head: ["POST /mcp HTTP/1.1", "Host: localhost:\(port)"] + common,
            body: body
        )
        #expect(fine.hasPrefix("HTTP/1.1 200 "))
        await harness.server.stop()
    }

    @Test("GET and DELETE /mcp are 405 over the wire")
    func getAndDelete() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        for method in ["GET", "DELETE"] {
            let reply = try await WebhookClient.send(
                method, port: port, path: "/mcp", headers: ["Authorization": "Bearer \(MCPTest.token)"]
            )
            #expect(reply.status == 405)
            #expect(reply.response.value(forHTTPHeaderField: "Allow") == "POST")
        }
        await harness.server.stop()
    }

    @Test("rotation: once setToken swaps the token the old value is refused at once")
    func rotation() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        let ping: JSONValue = ["jsonrpc": "2.0", "id": 1, "method": "ping"]
        #expect(try await MCPClient.post(port: port, ping).status == 200)
        let fresh = MCPToken.generate()
        await harness.server.setToken(fresh)
        #expect(try await MCPClient.post(port: port, ping).status == 401)
        #expect(try await MCPClient.post(port: port, ping, token: fresh).status == 200)
        await harness.server.stop()
    }

    @Test("rotation applies to a connection that opened before it: the token is read once the request is in")
    func rotationOnOpenConnection() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        let body = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}"
        let connection = try NWConnection(
            host: "127.0.0.1", port: #require(NWEndpoint.Port(rawValue: port)), using: .tcp
        )
        connection.start(queue: DispatchQueue(label: "mcp-rotation-client"))
        defer { connection.cancel() }
        let head = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Type: application/json\r\n"
            + "Authorization: Bearer \(MCPTest.token)\r\nContent-Length: \(body.utf8.count)\r\n\r\n"
        await Self.send(Data(head.utf8), on: connection)
        await waitForSleeper(on: harness.clock)
        await harness.server.setToken(MCPToken.generate())
        await Self.send(Data(body.utf8), on: connection)
        var received = Data()
        while case let .data(chunk) = await connection.receiveChunk() {
            received.append(chunk)
        }
        #expect((String(bytes: received, encoding: .utf8) ?? "").hasPrefix("HTTP/1.1 401 "))
        await harness.server.stop()
    }

    private static func send(_ data: Data, on connection: NWConnection) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.send(content: data, completion: .contentProcessed { _ in continuation.resume() })
        }
    }

    @Test("a body over maxBodyBytes is 413")
    func bodyCap() async throws {
        let harness = await MCPServerHarness(configuration: .init(enabled: true, port: 0, maxBodyBytes: 64))
        guard let port = await harness.start() else { return }
        let big: JSONValue = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "ping",
            "params": ["pad": .string(String(repeating: "x", count: 200))],
        ]
        #expect(try await MCPClient.post(port: port, big).status == 413)
        #expect(MCPServerConfiguration().maxBodyBytes == 1 << 20)
        await harness.server.stop()
    }

    @Test("a connection that sends nothing is closed after readTimeout on the injected clock")
    func readTimeout() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        async let reply = WebhookClient.raw(port: port, send: nil)
        await waitForSleeper(on: harness.clock, deadline: MCPTest.epoch.addingTimeInterval(10))
        await harness.clock.advance(by: 10)
        #expect(try await reply.isEmpty)
        await harness.server.stop()
    }

    @Test("at maxConnections open, one more is closed at once; the defaults are 32 connections and 10 s")
    func connectionCap() async throws {
        let harness = await MCPServerHarness(configuration: .init(enabled: true, port: 0, maxConnections: 2))
        guard let port = await harness.start() else { return }
        var idle: [NWConnection] = []
        defer { idle.forEach { $0.cancel() } }
        for _ in 0 ..< 2 {
            let connection = try NWConnection(
                host: "127.0.0.1", port: #require(NWEndpoint.Port(rawValue: port)), using: .tcp
            )
            connection.start(queue: DispatchQueue(label: "mcp-idle-client"))
            idle.append(connection)
        }
        let deadline = ContinuousClock.now + testWaitLimit
        while await harness.server.openConnectionCount < 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await harness.server.openConnectionCount == 2)
        let refused = try await WebhookClient.raw(port: port, send: Data("POST /mcp HTTP/1.1\r\n\r\n".utf8))
        #expect(refused.isEmpty)
        #expect(MCPServerConfiguration().maxConnections == 32)
        #expect(MCPServerConfiguration().readTimeout == 10)
        await harness.server.stop()
    }

    @Test("each tools/call writes one line: tool, ok or error, milliseconds; never an argument")
    func callLines() async throws {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        _ = try await MCPClient.post(port: port, MCPTest.callBody("echo", ["text": "do-not-log-me"]))
        _ = try await MCPClient.post(port: port, MCPTest.callBody("echo", ["fail": true]))
        let calls = harness.lines.all.filter { $0.hasPrefix("mcp: echo") }
        #expect(calls.count == 2)
        #expect(calls.first?.range(of: #"^mcp: echo ok \d+$"#, options: .regularExpression) != nil)
        #expect(calls.last?.range(of: #"^mcp: echo error \d+$"#, options: .regularExpression) != nil)
        #expect(!harness.lines.all.joined().contains("do-not-log-me"))
        let status = await harness.server.status
        #expect(status.calls == 2)
        #expect(status.lastTool == "echo")
        #expect(status.lastCallAt == MCPTest.epoch)
        await harness.server.stop()
    }

    @Test("state lines: listening on 127.0.0.1:<port>, then off on stop")
    func stateLines() async {
        let harness = await MCPServerHarness()
        guard let port = await harness.start() else { return }
        #expect(harness.lines.all.contains("mcp listening on 127.0.0.1:\(port)"))
        await harness.server.stop()
        #expect(await harness.server.state == .off)
        #expect(harness.lines.all.last == "mcp off")
    }

    @Test("reconfigure with enabled false stops; with enabled true starts again")
    func reconfigure() async throws {
        let harness = await MCPServerHarness()
        guard await harness.start() != nil else { return }
        await harness.server.reconfigure(.init(enabled: false, port: 0))
        #expect(await harness.server.state == .off)
        await harness.server.reconfigure(.init(enabled: true, port: 0))
        guard let port = await MCPServerHarness.port(of: harness.server) else { return }
        #expect(try await MCPClient.post(port: port, ["jsonrpc": "2.0", "id": 1, "method": "ping"]).status == 200)
        await harness.server.stop()
    }

    @Test("a port already taken shows as failed, not a throw")
    func portTaken() async {
        let first = await MCPServerHarness()
        guard let port = await first.start() else { return }
        let second = await MCPServerHarness(configuration: .init(enabled: true, port: port))
        await second.server.start()
        guard case .failed = await second.server.state else {
            await Issue.record("expected failed, got \(second.server.state)")
            await first.server.stop()
            return
        }
        #expect(second.lines.all.last?.hasPrefix("mcp failed: ") == true)
        await first.server.stop()
    }
}
