// MCPTools+Devices — the tool list and `list_devices` (ADR 0039 §4 tool 1): the devices the hub holds, as the app
// last saw them. No hardware read: `state` is the hub's last-known values.

import DeviceKit
import FlowEngine
import Foundation

/// The thirteen tools of ADR 0039 §4 (amended by ADR 0042 §10: `list_commands`, then ADR 0043 §8: `list_docs` and
/// `read_doc` last), in their fixed order, over a runtime held weakly (the runtime owns the server).
enum MCPTools {
    static func all(runtime: AppRuntime) -> [MCPTool] {
        let source = MCPRuntimeSource(runtime: runtime)
        return [
            listDevices(source), listFlows(source), getFlow(source), validateFlow(source),
            createOrUpdateFlow(source), listRuns(source), getRun(source), queryTable(source), runtimeStatus(source),
            listCredentials(source), listCommands(source), listDocs(runtime.docs), readDoc(runtime.docs),
            listDashboards(source), getDashboard(source), validateDashboard(source), createOrUpdateDashboard(source),
            listCapabilityAliases(source), createOrUpdateCapabilityAlias(source),
        ]
    }

    static func listDevices(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "list_devices",
            title: "List devices",
            description: """
            The HomeKit devices of one home (home; default the home selected in the app), as the app last saw \
            them: id, name, home, room, type, capabilities (slug, read_only, range), reachability, last-known state \
            and custom capability names. Use the ids in a device_map. Sorted by room, then name. No live reads.
            """,
            inputSchema: MCPTool.schema([
                "room": MCPTool.property("string", "Only devices in the room with exactly this name."),
                "type": MCPTool.property("string", "Only devices of this type (a device type such as light, lock)."),
                "capability": MCPTool.property("string", "Only devices with this capability slug (e.g. power)."),
                "home": MCPTool.homeProperty,
            ]),
            handler: { arguments throws(MCPToolFailure) in
                let scope = try await source.homeScope(arguments.string("home"))
                let room = try arguments.string("room")
                let type = try arguments.string("type")
                let capability = try arguments.string("capability")
                let devices = try await source.hub().devices().filter { device in
                    scope
                        .contains(device.home?.id) && (room == nil || device.room == room) &&
                        (type == nil || device.type.rawValue == type)
                        && (capability == nil || device.capabilities.contains { $0.stringValue == capability })
                }
                let sorted = byRoomThenName(devices)
                return [
                    "devices": .array(sorted.map(deviceJSON)), "count": .number(Double(sorted.count)),
                    "home": scope.json,
                ]
            }
        )
    }

    /// Room (alphabetical, no room last), then name, then id (ADR 0039 §4 tool 1).
    static func byRoomThenName(_ devices: [Device]) -> [Device] {
        devices.sorted { lhs, rhs in
            switch (lhs.room, rhs.room) {
            case let (left?, right?)
                where left != right: return left.localizedStandardCompare(right) == .orderedAscending
            case (nil, _?): return false
            case (_?, nil): return true
            default:
                if lhs.name != rhs.name {
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
                return lhs.id.rawValue < rhs.id.rawValue
            }
        }
    }

    static func deviceJSON(_ device: Device) -> JSONValue {
        let capabilities: [JSONValue] = device.capabilities.map { capability in
            let range: JSONValue = device.range(of: capability).map { range in
                ["min": number(range.min), "max": number(range.max), "step": number(range.step)]
            } ?? .null
            return [
                "slug": .string(capability.stringValue),
                "read_only": .bool(!device.canWrite(capability)),
                "range": range,
            ]
        }
        var aliases: [String: JSONValue] = [:]
        for capability in device.capabilities where capability.isVendor {
            aliases[capability.stringValue] = .string(device.displayName(of: capability))
        }
        return [
            "id": .string(device.id.rawValue),
            "backend": .string(device.backend),
            "name": .string(device.name),
            "home": device.home.map { ["id": .string($0.id.rawValue), "name": .string($0.name)] } ?? .null,
            "room": .optional(device.room),
            "type": .string(device.type.rawValue),
            "capabilities": .array(capabilities),
            "reachable": .bool(device.reachable),
            "last_seen": MCPTime.string(device.lastSeen),
            "state": .object(device.state),
            "aliases": .object(aliases),
        ]
    }

    private static func number(_ value: Double?) -> JSONValue {
        value.map(JSONValue.number) ?? .null
    }
}

/// The runtime seams the tools call, each failing as `isError` while the runtime is stopped.
struct MCPRuntimeSource: Sendable {
    weak var runtime: AppRuntime?

    func require() throws(MCPToolFailure) -> AppRuntime {
        guard let runtime else { throw MCPToolFailure("Sereno is shutting down.") }
        return runtime
    }

    func hub() async throws(MCPToolFailure) -> DeviceHub {
        guard let hub = try await require().deviceHub else { throw Self.notRunning }
        return hub
    }

    static let notRunning = MCPToolFailure("Sereno's runtime is not running.")
}
