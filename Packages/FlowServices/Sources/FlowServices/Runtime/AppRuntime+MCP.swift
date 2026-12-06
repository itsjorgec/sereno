// AppRuntime+MCP — the MCP server's lifecycle and Settings › MCP's calls (ADR 0039 §1, §3, §6): the stored
// `mcp.*` settings, the token (created on first use, rotated on demand, kept when access is turned off), the URL,
// the Claude Code connect line and the JSON snippet for other clients. The server starts in `start()` only when
// `mcp.enabled` is true and stops in `stop()`.

import FlowFormat
import FlowStore
import Foundation

public extension AppRuntime {
    /// The stored Settings › MCP values (`mcp.enabled`, `mcp.port`) over the runtime's defaults.
    func loadMCPConfiguration() async -> MCPServerConfiguration {
        guard let database = system?.database else { return configuration.mcp }
        return await Self.mcpConfiguration(from: database, defaults: configuration.mcp)
    }

    /// Stores `mcp.enabled` and `mcp.port`, then starts (creating the token if none exists) or stops the server.
    /// A port that cannot be bound shows in ``RuntimeStatus/mcp`` as `.failed`, not as a throw.
    /// - Throws: ``AppRuntimeError/notRunning``; a settings write or a token store error (the server stays off).
    func reconfigureMCP(_ configuration: MCPServerConfiguration) async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        try await system.database.setSetting(SettingsKey.mcpEnabled, to: .bool(configuration.enabled))
        try await system.database.setSetting(SettingsKey.mcpPort, to: .number(Double(configuration.port)))
        guard configuration.enabled else {
            await system.mcp.reconfigure(configuration)
            Self.logger.notice("mcp access turned off")
            return
        }
        do {
            try await system.mcp.setToken(ensureToken(in: system))
        } catch {
            await system.mcp.reconfigure(MCPServerConfiguration(enabled: false, port: configuration.port))
            await system.mcp.fail("the token could not be stored")
            throw error
        }
        await system.mcp.reconfigure(configuration)
    }

    /// The token, creating and storing one when none exists. Settings › MCP shows it only after Touch ID.
    /// - Throws: ``AppRuntimeError/notRunning``; a token store error.
    func mcpToken() async throws -> String {
        guard let system else { throw AppRuntimeError.notRunning }
        let token = try await ensureToken(in: system)
        await system.mcp.setToken(token)
        return token
    }

    /// Replaces the token: the new value is stored, then swapped into the server, so the old one is refused from
    /// the moment this returns (ADR 0039 §3).
    /// - Throws: ``AppRuntimeError/notRunning``; a token store error (the old token then stays valid).
    func rotateMCPToken() async throws -> String {
        guard let system else { throw AppRuntimeError.notRunning }
        let token = MCPToken.generate()
        try await system.mcpTokens.setToken(token)
        await system.mcp.setToken(token)
        Self.logger.notice("mcp token rotated")
        return token
    }

    /// `http://127.0.0.1:<port>/mcp`, the server's one endpoint (ADR 0039 §1). Not a secret.
    static func mcpURL(port: UInt16) -> String {
        "http://127.0.0.1:\(port)/mcp"
    }

    /// `claude mcp add --transport http sereno http://127.0.0.1:<port>/mcp --header "Authorization: Bearer <token>"`
    /// (ADR 0039 §1), the Claude Code form.
    static func mcpConnectLine(port: UInt16, token: String) -> String {
        "claude mcp add --transport http sereno \(mcpURL(port: port)) "
            + "--header \"Authorization: Bearer \(token)\""
    }

    /// The `mcpServers` JSON most other MCP clients read (ADR 0039 §6 note 2026-11-17), two-space indented, keys in a
    /// fixed order, the headers object on one line:
    /// `{ "mcpServers": { "sereno": { "url": "…", "headers": { "Authorization": "Bearer <token>" } } } }`.
    static func mcpConnectJSON(port: UInt16, token: String) -> String {
        let url = jsonString(mcpURL(port: port))
        let authorization = jsonString("Bearer \(token)")
        return """
        {
          "mcpServers": {
            "sereno": {
              "url": \(url),
              "headers": { "Authorization": \(authorization) }
            }
          }
        }
        """
    }

    /// `value` as a quoted JSON string (quotes, backslashes and control characters escaped).
    private static func jsonString(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

extension AppRuntime {
    /// `defaults` with `enabled` and `port` from the stored `mcp.*` settings (unreadable values keep the defaults).
    static func mcpConfiguration(
        from database: AppDatabase,
        defaults: MCPServerConfiguration
    ) async -> MCPServerConfiguration {
        var configuration = defaults
        if let enabled = try? await database.setting(SettingsKey.mcpEnabled)?.boolValue {
            configuration.enabled = enabled
        }
        if let port = try? await database.setting(SettingsKey.mcpPort)?.intValue, let value = UInt16(exactly: port) {
            configuration.port = value
        }
        return configuration
    }

    /// The server over the thirteen tools, holding this runtime weakly (the runtime owns it).
    func makeMCPServer(configuration: MCPServerConfiguration) -> MCPServer {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? FlowFormat.currentAppVersion
        let bus = bus
        return MCPServer(
            configuration: configuration,
            clock: clock,
            protocol: MCPProtocol(tools: MCPTools.all(runtime: self), serverVersion: version),
            onChange: { bus.publish(.mcpChanged) }
        )
    }

    /// Launch: when `mcp.enabled` is stored true, load the token (creating one when the Keychain has none, e.g. a
    /// restored database) and start listening. Never throws: a failure shows in ``RuntimeStatus/mcp``.
    func startMCPIfEnabled(_ system: RuntimeSystem) async {
        guard system.mcp.configuration.enabled else { return }
        do {
            try await system.mcp.setToken(ensureToken(in: system))
        } catch {
            Self.logger.error("mcp token unavailable: \(String(describing: type(of: error)), privacy: .public)")
            await system.mcp.fail("the token could not be read")
            return
        }
        await system.mcp.start()
    }

    /// The stored token, or a new one stored now.
    private func ensureToken(in system: RuntimeSystem) async throws -> String {
        if let token = try await system.mcpTokens.token() {
            return token
        }
        let token = MCPToken.generate()
        try await system.mcpTokens.setToken(token)
        return token
    }
}
