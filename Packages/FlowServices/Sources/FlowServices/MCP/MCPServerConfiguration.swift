// MCPServerConfiguration — the values the MCP listener takes and the status it reports (ADR 0039 §1, §5, §6).

import Foundation

/// Settings › Claude (ADR 0039 §6) plus the listener limits ADR 0039 §1 reuses from the webhook (ADR 0026 §3).
public struct MCPServerConfiguration: Sendable, Hashable, Codable {
    /// The default port, reserved by PRD §5.4 and ADR 0020 for the MCP server (ADR 0039 §1).
    public static let defaultPort: UInt16 = 8643

    /// Whether the listener runs ("Allow Claude on this Mac"); off by default.
    public var enabled: Bool
    /// The TCP port on `127.0.0.1`; `0` asks the system for an ephemeral one (tests).
    public var port: UInt16
    /// The largest accepted body; a larger `Content-Length` is `413`.
    public var maxBodyBytes: Int
    /// The largest accepted header block; larger is `431`.
    public var maxHeaderBytes: Int
    /// The most header fields one request may carry; more is `431`.
    public var maxHeaderCount: Int
    /// Connections served at once; one more is closed straight away.
    public var maxConnections: Int
    /// Seconds a connection has to deliver one whole request before it is closed.
    public var readTimeout: TimeInterval

    public init(
        enabled: Bool = false,
        port: UInt16 = MCPServerConfiguration.defaultPort,
        maxBodyBytes: Int = 1 << 20,
        maxHeaderBytes: Int = 16 << 10,
        maxHeaderCount: Int = 100,
        maxConnections: Int = 32,
        readTimeout: TimeInterval = 10
    ) {
        self.enabled = enabled
        self.port = port
        self.maxBodyBytes = maxBodyBytes
        self.maxHeaderBytes = maxHeaderBytes
        self.maxHeaderCount = maxHeaderCount
        self.maxConnections = maxConnections
        self.readTimeout = readTimeout
    }
}

/// What the MCP server is doing, for Settings › Claude, the console and diagnostics (ADR 0039 §5).
public struct MCPStatus: Sendable, Equatable, Hashable {
    public enum State: Sendable, Equatable, Hashable {
        case off
        /// Accepting connections on `127.0.0.1:<port>` (the bound port, also when the configuration asked for `0`).
        case listening(port: UInt16)
        /// The listener could not start or died (the port is taken, the token is unavailable); for Settings.
        case failed(String)
    }

    public var state: State
    /// `tools/call` requests answered since launch.
    public var calls: Int
    /// The name of the last tool called; never its arguments.
    public var lastTool: String?
    public var lastCallAt: Date?

    public init(state: State = .off, calls: Int = 0, lastTool: String? = nil, lastCallAt: Date? = nil) {
        self.state = state
        self.calls = calls
        self.lastTool = lastTool
        self.lastCallAt = lastCallAt
    }
}

public extension MCPStatus.State {
    /// `mcp listening on 127.0.0.1:<port>`, `mcp off` or `mcp failed: <reason>` (ADR 0039 §5).
    var consoleLine: String {
        switch self {
        case .off: "mcp off"
        case let .listening(port): "mcp listening on 127.0.0.1:\(port)"
        case let .failed(reason): "mcp failed: \(reason)"
        }
    }

    /// `off`, `listening on 127.0.0.1:<port>` or `failed: <reason>`, for diagnostics.
    var label: String {
        String(consoleLine.dropFirst("mcp ".count))
    }
}
