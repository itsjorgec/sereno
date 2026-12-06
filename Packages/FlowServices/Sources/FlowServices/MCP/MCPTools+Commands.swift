// MCPTools+Commands — `list_commands` (ADR 0042 §10, ADR 0039 amended: the eleventh tool). Read-only: the commands
// in Sereno's scripts folder with their header and status. Never file contents, a hash, a path, stderr or last-run
// output. There is no approve, run, test, reveal or write tool, and this file reads only `commandCatalog()`.

import FlowEngine
import Foundation

extension MCPTools {
    static func listCommands(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "list_commands",
            title: "List commands",
            description: """
            The scripts in Sereno's scripts folder that a Run Command step can name, sorted by name: name (the \
            slug a Flow uses in config.command), title, description, output (json, text or none), timeout_seconds, \
            params (id, type, required, default, min, max, pattern, enum, flag, help) and status (ready, \
            needs_approval, changed, not_executable or invalid, with issue_line for an invalid header). Only a \
            ready command runs. Never invent a slug; the user adds scripts to the folder and approves them in \
            Settings › Commands, which this server cannot do.
            """,
            inputSchema: MCPTool.schema(),
            handler: { _ throws(MCPToolFailure) in
                let snapshot = try await source.require().commandCatalog()
                let commands = snapshot.commands.compactMap(commandJSON)
                return ["commands": .array(commands), "available": .bool(snapshot.available)]
            }
        )
    }

    /// One `list_commands` entry; `nil` for a status MCP never lists.
    static func commandJSON(_ listing: CommandListing) -> JSONValue? {
        guard let status = listing.status.mcpValue else { return nil }
        let spec = listing.spec
        var issueLine = JSONValue.null
        if case let .invalid(line, _) = listing.status {
            issueLine = .optional(line)
        }
        return [
            "name": .string(listing.slug),
            "title": .optional(spec?.name),
            "description": .optional(spec?.description),
            "output": .optional(spec?.output.rawValue),
            "timeout_seconds": .optional(spec?.timeoutSeconds),
            "params": .array((spec?.params ?? []).map(paramJSON)),
            "status": .string(status),
            "issue_line": issueLine,
        ]
    }

    static func paramJSON(_ param: CommandParam) -> JSONValue {
        let type = switch param.type {
        case .enumeration: "enum"
        default: param.type.headerText
        }
        return [
            "id": .string(param.id),
            "type": .string(type),
            "required": .bool(param.isRequired),
            "default": param.defaultValue ?? .null,
            "min": param.min.map(JSONValue.number) ?? .null,
            "max": param.max.map(JSONValue.number) ?? .null,
            "pattern": .optional(param.pattern),
            "enum": param.type.members.map { .array($0.map(JSONValue.string)) } ?? .null,
            "flag": .optional(param.flag?.headerText),
            "help": .optional(param.help),
        ]
    }
}
