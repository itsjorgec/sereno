// MCPProtocol — the MCP methods the server answers (ADR 0039 §2): `initialize`, `notifications/initialized`,
// `ping`, `tools/list` and `tools/call`, over the handshake revisions 2025-11-25, 2025-06-18 and 2025-03-26.
// Stateless: every request is served on its own, `initialize` or not.

import FlowEngine
import Foundation

/// What one `tools/call` did, for the console line and the status counters (ADR 0039 §5): never an argument.
struct MCPToolCallRecord: Sendable, Hashable {
    var tool: String
    var isError: Bool
    var milliseconds: Int
}

/// The method layer: JSON-RPC requests in, results or JSON-RPC errors out. Pure over its tools.
struct MCPProtocol: Sendable {
    /// The revisions v1 speaks, newest first (ADR 0039 §2).
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    /// What `initialize` answers when the client asks for a revision this server does not speak.
    static let latestVersion = "2025-11-25"
    /// What a request without `MCP-Protocol-Version` is read as (the specification's rule).
    static let defaultHeaderVersion = "2025-03-26"

    /// The one paragraph `initialize` returns so the model does not try what the server cannot do (ADR 0039 §2, §4).
    static let instructions = """
    Sereno is a home automation app on this Mac. Its tools read the HomeKit devices it knows (last-known state, \
    no live reads), its Flows and their run history, its user tables and built-in views (read-only SELECT), its \
    runtime status and the names of its credentials, and they validate and save Flows as sereno.flow documents, \
    dashboards as sereno.dashboard documents and capability aliases. A saved Flow is always disabled: the user \
    reviews it on the canvas and enables it in the app. A dashboard is replaced only when this server created it \
    and nobody changed it in the app since; an alias an enabled Flow uses, or a writable one, is not changed. This \
    server cannot run, enable, disable or delete a Flow, cannot delete a dashboard or an alias, cannot replace an \
    enabled Flow, cannot write to or read live from a device, cannot reveal a credential value, and has no \
    resources or prompts.
    """

    let tools: [MCPTool]
    let serverVersion: String

    /// Answers one request: the `result` value, or a JSON-RPC error. `onToolCall` hears every `tools/call` that
    /// reached a tool.
    func handle(
        method: String,
        params: JSONValue?,
        onToolCall: @Sendable (MCPToolCallRecord) async -> Void = { _ in }
    ) async -> Result<JSONValue, JSONRPCError> {
        switch method {
        case "initialize": initialize(params)
        case "ping": .success([:])
        case "tools/list": listTools(params)
        case "tools/call": await callTool(params, onToolCall: onToolCall)
        default: .failure(.unknownMethod(method))
        }
    }

    private func initialize(_ params: JSONValue?) -> Result<JSONValue, JSONRPCError> {
        guard params == nil || params?.objectValue != nil else { return .failure(.params("params must be an object.")) }
        let requested = params?["protocolVersion"]?.stringValue
        let version = requested.flatMap { Self.supportedVersions.contains($0) ? $0 : nil } ?? Self.latestVersion
        return .success([
            "protocolVersion": .string(version),
            "capabilities": ["tools": [:]],
            "serverInfo": ["name": "sereno", "version": .string(serverVersion)],
            "instructions": .string(Self.instructions),
        ])
    }

    /// The thirteen tools in their fixed order; `cursor` is accepted and ignored (one page).
    private func listTools(_ params: JSONValue?) -> Result<JSONValue, JSONRPCError> {
        guard params == nil || params?.objectValue != nil else { return .failure(.params("params must be an object.")) }
        return .success(["tools": .array(tools.map(\.listing))])
    }

    private func callTool(
        _ params: JSONValue?,
        onToolCall: @Sendable (MCPToolCallRecord) async -> Void
    ) async -> Result<JSONValue, JSONRPCError> {
        guard case let .object(members)? = params else { return .failure(.params("params must be an object.")) }
        guard case let .string(name)? = members["name"] else {
            return .failure(.params("params.name must name a tool."))
        }
        guard let tool = tools.first(where: { $0.name == name }) else {
            return .failure(.params("Unknown tool: \(name)"))
        }
        let arguments: JSONValue
        switch members["arguments"] {
        case nil, .null?: arguments = [:]
        case let .object(values)?: arguments = .object(values)
        default: return .failure(.params("params.arguments must be an object."))
        }
        let started = ContinuousClock.now
        let result = await tool.call(arguments)
        let elapsed = ContinuousClock.now - started
        let milliseconds = Int(elapsed.components.seconds * 1000 + elapsed.components
            .attoseconds / 1_000_000_000_000_000)
        await onToolCall(MCPToolCallRecord(tool: name, isError: result.isError, milliseconds: milliseconds))
        return .success(result.json)
    }
}
