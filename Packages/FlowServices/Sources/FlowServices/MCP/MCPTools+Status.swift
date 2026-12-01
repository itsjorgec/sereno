// MCPTools+Status — `runtime_status` and `list_credentials` (ADR 0039 §4 tools 9 and 10). Credentials by name and
// kind only: never a value, a note or a last-used time.

import FlowEngine
import FlowStore
import Foundation

extension MCPTools {
    static func runtimeStatus(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "runtime_status",
            title: "Runtime status",
            description: """
            What the console and diagnostics say: runtime state, backends, device and Flow counts, registered \
            triggers, running and waiting runs, the last run, store write failures, the webhook listener, HomeKit \
            health, trigger issues, approval counts (approvals: numbers and channel kinds only), this server's \
            call counters (mcp), and the homes (id, name, selected, primary, missing, shared, devices, flows, \
            enabled_flows; counts elsewhere are totals over every home). Approvals cannot be listed, answered or \
            cancelled here.
            """,
            inputSchema: MCPTool.schema(),
            handler: { _ throws(MCPToolFailure) in
                let status = try await source.require().status
                guard case var .object(report) = JSONValue.encoding(RuntimeStatusReport(status)) else {
                    throw MCPToolFailure("Could not read the runtime status.")
                }
                report["mcp"] = [
                    "calls": .number(Double(status.mcp.calls)),
                    "last_tool": .optional(status.mcp.lastTool),
                    "last_call_at": MCPTime.string(status.mcp.lastCallAt),
                ]
                report["homes"] = homesJSON(status.homes)
                return .object(report)
            }
        )
    }

    static func listCredentials(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "list_credentials",
            title: "List credential names",
            description: """
            The credential names a Flow may reference as {{ credentials.<name> }}, with their kind, sorted by name. \
            Values are never returned.
            """,
            inputSchema: MCPTool.schema(),
            handler: { _ throws(MCPToolFailure) in
                let runtime = try source.require()
                guard let secrets = await runtime.secretStore,
                      let repository = await runtime.credentialRepository
                else {
                    throw MCPRuntimeSource.notRunning
                }
                do {
                    let names = try await secrets.names()
                    let kinds = try await Dictionary(
                        repository.all().map { ($0.name, $0.kind.rawValue) }, uniquingKeysWith: { first, _ in first }
                    )
                    let entries: [JSONValue] = names.sorted().map { name in
                        ["name": .string(name), "kind": .string(kinds[name] ?? CredentialKind.custom.rawValue)]
                    }
                    return ["credentials": .array(entries)]
                } catch {
                    throw MCPToolFailure("Could not list the credentials: \(error)")
                }
            }
        )
    }
}
