// MCPTestSupport — an MCPServer on an ephemeral loopback port with a stub tool set, an AppRuntime on SimulatedBackend
// with an in-memory MCP token store, and helpers to build requests and call tools (ADR 0039 test plan).

import DeviceKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Network
import SimulatedBackend
import Synchronization
import Testing

/// Collects the console lines a server writes.
final class LineLog: Sendable {
    private let lines = Mutex<[String]>([])

    var all: [String] {
        lines.withLock { $0 }
    }

    func append(_ line: String) {
        lines.withLock { $0.append(line) }
    }
}

enum MCPTest {
    static let epoch = Date(timeIntervalSince1970: 1_790_000_000)
    static let token = "test-token-0123456789abcdefghijklmnopqrstuv"

    /// A protocol over one tool, `echo`, that returns its arguments (or fails when `fail` is true).
    static func stubProtocol() -> MCPProtocol {
        let echo = MCPTool(
            name: "echo",
            title: "Echo",
            description: "Returns its arguments.",
            inputSchema: MCPTool.schema([
                "text": MCPTool.property("string", "Any text."),
                "fail": MCPTool.property("boolean", "Answer isError."),
            ]),
            handler: { arguments throws(MCPToolFailure) in
                if arguments.values["fail"] == true {
                    throw MCPToolFailure("asked to fail")
                }
                return .object(arguments.values)
            }
        )
        return MCPProtocol(tools: [echo], serverVersion: "test")
    }

    /// An `HTTPRequest` value as a well-behaved client sends it to `port`.
    static func request(
        _ body: JSONValue? = ["jsonrpc": "2.0", "id": 1, "method": "ping"],
        method: String = "POST",
        target: String = "/mcp",
        port: UInt16 = 8643,
        token: String? = MCPTest.token,
        headers: [String: String] = [:],
        omit: Set<String> = []
    ) -> HTTPRequest {
        var fields: [String: String] = [
            "host": "127.0.0.1:\(port)",
            "content-type": "application/json",
            "accept": "application/json, text/event-stream",
        ]
        if let token {
            fields["authorization"] = "Bearer \(token)"
        }
        for (name, value) in headers {
            fields[name.lowercased()] = value
        }
        for name in omit {
            fields[name] = nil
        }
        return HTTPRequest(
            method: method,
            target: target,
            headers: fields.sorted { $0.key < $1.key }.map { HTTPHeaderField(name: $0.key, value: $0.value) },
            body: body.map { Data($0.description.utf8) } ?? Data()
        )
    }

    /// The body of a response as JSON.
    static func json(_ response: HTTPResponse) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: response.body)
    }

    /// A JSON-RPC `tools/call` body.
    static func callBody(_ name: String, _ arguments: JSONValue = [:], id: JSONValue = 1) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": .string(name), "arguments": arguments]]
    }
}

/// An `MCPServer` over the stub protocol on an ephemeral loopback port.
struct MCPServerHarness {
    let server: MCPServer
    let clock: ManualClock
    let lines = LineLog()

    init(configuration: MCPServerConfiguration = .init(enabled: true, port: 0), token: String? = MCPTest.token) async {
        clock = ManualClock(now: MCPTest.epoch)
        let lines = lines
        server = MCPServer(
            configuration: configuration, clock: clock, protocol: MCPTest.stubProtocol(),
            log: { lines.append($0) }
        )
        await server.setToken(token)
    }

    /// Starts the listener and returns its port, or `nil` (a known issue) when loopback cannot bind here.
    func start() async -> UInt16? {
        await server.start()
        return await Self.port(of: server)
    }

    static func port(of server: MCPServer) async -> UInt16? {
        if case let .listening(port) = await server.state {
            return port
        }
        await withKnownIssue("loopback listener could not bind: \(server.state)") {
            Issue.record("listener unavailable")
        }
        return nil
    }
}

enum MCPClient {
    /// POSTs `body` to `/mcp` with the token and a JSON content type.
    static func post(
        port: UInt16,
        _ body: JSONValue,
        token: String? = MCPTest.token,
        headers: [String: String] = [:]
    ) async throws -> HTTPResult {
        var all = ["Content-Type": "application/json"]
        if let token {
            all["Authorization"] = "Bearer \(token)"
        }
        all.merge(headers) { $1 }
        return try await WebhookClient.send(port: port, path: "/mcp", headers: all, body: Data(body.description.utf8))
    }

    /// A raw request with exactly the given head and body (no fields added).
    static func raw(port: UInt16, head: [String], body: String = "") async throws -> String {
        let text = [head.joined(separator: "\r\n"), "", body].joined(separator: "\r\n")
        let data = try await WebhookClient.raw(port: port, send: Data(text.utf8))
        return String(bytes: data, encoding: .utf8) ?? ""
    }
}

/// An `AppRuntime` on `SimulatedBackend` (the `Fixtures/devices.json` Home) with an in-memory MCP token store and
/// both listeners on ephemeral ports.
struct MCPRuntimeHarness {
    let runtime: AppRuntime
    let clock: ManualClock
    let tokens: InMemoryMCPTokenStore
    let secrets: InMemorySecretStore
    let transport: ScriptedTransport

    init(
        mcp: MCPServerConfiguration = .init(port: 0),
        databaseURL: URL? = nil,
        token: String? = nil,
        secrets: [String: String] = ["api": "sk-live-value-1234567890"]
    ) throws {
        let clock = ManualClock(now: RuntimeHarness.t0)
        let backend = try SimulatedBackend(
            id: "homekit", snapshotData: Data(contentsOf: RuntimeHarness.fixture("devices.json"))
        )
        let tokens = InMemoryMCPTokenStore(token)
        let secrets = InMemorySecretStore(secrets)
        let transport = ScriptedTransport()
        self.clock = clock
        self.tokens = tokens
        self.secrets = secrets
        self.transport = transport
        runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(
                databaseURL: databaseURL, webhook: WebhookServerConfiguration(port: 0), mcp: mcp,
                mcpTokens: { _ in tokens }
            ),
            backends: [backend],
            clock: clock,
            notificationChannels: [RecordingNotificationChannel()],
            transport: transport,
            secrets: { _ in secrets }
        )
    }

    /// Starts the runtime and waits until the simulated Home is connected.
    func start(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        await runtime.start()
        let deadline = ContinuousClock.now + testWaitLimit
        while ContinuousClock.now < deadline {
            if await runtime.status.backendStates.values.allSatisfy({ $0 == .connected }) {
                // The homes cache is written after connect; sync it now so the default home is known (ADR 0041).
                await runtime.refreshHomes()
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting for the simulated Home", sourceLocation: sourceLocation)
    }

    /// The thirteen tools over this runtime, as the server builds them.
    var mcp: MCPProtocol {
        MCPProtocol(tools: MCPTools.all(runtime: runtime), serverVersion: "test")
    }

    /// Calls `tool` through `tools/call` and returns the call result object.
    func call(_ tool: String, _ arguments: JSONValue = [:]) async throws -> ToolAnswer {
        let result = await mcp.handle(method: "tools/call", params: ["name": .string(tool), "arguments": arguments])
        guard case let .success(value) = result else {
            Issue.record("tools/call \(tool) was a protocol error: \(result)")
            return ToolAnswer(raw: .null)
        }
        return ToolAnswer(raw: value)
    }

    /// Saves `flow` through the runtime's repository and applies it, like the editor's save.
    @discardableResult
    func save(_ flow: Flow) async throws -> Flow {
        let repository = try #require(await runtime.flowRepository)
        let saved = try await repository.save(flow, at: clock.now)
        await runtime.apply(flow: saved)
        return saved
    }

    /// Runs `flow` once through the editor's Run and waits for the run to finish.
    func runOnce(_ flow: Flow) async throws -> Run {
        let id = try await runtime.runFlow(flowID: flow.id)
        let repository = try #require(await runtime.runRepository)
        let deadline = ContinuousClock.now + testWaitLimit
        while ContinuousClock.now < deadline {
            if let run = try await repository.run(id: id), run.status != .running {
                return run
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting for run \(id)")
        return try #require(try await repository.run(id: id))
    }

    static let lampID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291"
    static let kitchenID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000008:00000043-0000-1000-8000-0026BB765291"
    /// The fixture's two invented homes (`Fixtures/devices.json`): Home A is primary, Beach House is shared.
    static let homeA = "0A000000-0000-4000-8000-00000000000A"
    static let beachHouse = "0B000000-0000-4000-8000-00000000000B"
    /// Beach House's Living Room Lamp.
    static let beachLampID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B1:00000043-0000-1000-8000-0026BB765291"
}

/// One `tools/call` result object.
struct ToolAnswer {
    var raw: JSONValue

    var isError: Bool {
        raw["isError"] == true
    }

    var structured: JSONValue {
        raw["structuredContent"] ?? .null
    }

    var text: String {
        raw["content"]?[0]?["text"]?.stringValue ?? ""
    }
}

/// A `sereno.flow` document as JSON: a schedule trigger feeding a Device Action on `$device.<ref>`.
func lampDocument(slug: String = "evening_lamp", ref: String = "lamp", name: String = "Evening lamp") -> JSONValue {
    [
        "format": "sereno.flow",
        "format_version": 1,
        "flow": ["slug": .string(slug), "name": .string(name)],
        "actions": [
            [
                "slug": "at_seven", "type": "schedule", "name": "At seven",
                "config": ["mode": "cron", "expression": "0 19 * * *"], "position": ["x": 0, "y": 0],
            ],
            [
                "slug": "lamp_on", "type": "device_action", "name": "Lamp on",
                "config": [
                    "device_id": .string("$device.\(ref)"), "capability": "on_off", "value": true,
                ],
                "position": ["x": 240, "y": 0],
            ],
        ],
        "edges": [["from": "at_seven", "to": "lamp_on"]],
        "device_refs": .object([
            ref: ["type": "light", "capabilities": ["on_off", "brightness"], "hint": "Living Room"],
        ]),
    ]
}
