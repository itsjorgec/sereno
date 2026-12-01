// MCPTools+Homes — the optional `home` argument of the MCP tools (ADR 0041 §8): a home id, or a name that matches
// exactly one home; without it the app's selected home. A selector, not a capability: every device and Flow it can
// name was listed before homes existed, and ADR 0039's limits are unchanged.

import FlowEngine
import FlowStore
import Foundation

/// The home a tool call works in. `id == nil` only when Sereno knows no home (HomeKit not connected yet, or a
/// backend without homes): the tool then behaves as before homes, over everything.
struct MCPHomeScope: Sendable, Hashable {
    var id: HomeID?
    /// Every cached home's name by id (removed ones too), for the `home` member of results.
    var names: [HomeID: String]

    /// Everything, no home known.
    static let unscoped = MCPHomeScope(id: nil, names: [:])

    /// Whether something in `home` is in scope: always when unscoped, else only that home.
    func contains(_ home: HomeID?) -> Bool {
        id == nil || home == id
    }

    /// `{ id, name }` for `home`, `null` without one. A home missing from the cache keeps its id and an empty name.
    func json(_ home: HomeID?) -> JSONValue {
        guard let home else { return .null }
        return ["id": .string(home.rawValue), "name": .string(names[home] ?? "")]
    }

    /// The scope's own home as `{ id, name }`, or `null`.
    var json: JSONValue {
        json(id)
    }
}

extension MCPTool {
    /// The `home` property every home-aware tool lists.
    static let homeProperty = property(
        "string",
        "The home to work in: a home id, or a home name that matches exactly one home (runtime_status lists them). "
            + "Default: the home selected in the app."
    )
}

extension MCPRuntimeSource {
    /// Resolves `argument` (ADR 0041 §8): `nil` is the app's selected home; otherwise an exact id, else an exact
    /// name matching one home. An ambiguous name fails listing the candidates' ids and names; an unknown one fails
    /// listing every home. With no home known, `nil` is ``MCPHomeScope/unscoped`` and any argument fails.
    func homeScope(_ argument: String?) async throws(MCPToolFailure) -> MCPHomeScope {
        let runtime = try require()
        guard let database = await runtime.database else { throw Self.notRunning }
        let records: [HomeRecord]
        do {
            records = try await HomeRepository(database: database).homes(includingRemoved: true)
        } catch {
            throw MCPToolFailure("Could not read the homes: \(error)")
        }
        let names = Dictionary(records.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        guard let argument else {
            let selected = await runtime.selectedHome()
            return selected.map { MCPHomeScope(id: $0, names: names) } ?? .unscoped
        }
        guard !records.isEmpty else {
            throw MCPToolFailure("Sereno knows no homes yet; leave out home.")
        }
        if let record = records.first(where: { $0.id.rawValue == argument }) {
            return MCPHomeScope(id: record.id, names: names)
        }
        let named = records.filter { $0.name == argument }
        let list = { (homes: [HomeRecord]) -> JSONValue in
            .array(homes.map { ["id": .string($0.id.rawValue), "name": .string($0.name)] })
        }
        switch named.count {
        case 1:
            return MCPHomeScope(id: named[0].id, names: names)
        case 0:
            throw MCPToolFailure(
                "No home has the id or name \"\(argument)\". Homes: \(list(records).description)",
                details: ["homes": list(records)]
            )
        default:
            throw MCPToolFailure(
                "\(named.count) homes are named \"\(argument)\"; pass one of their ids: \(list(named).description)",
                details: ["candidates": list(named)]
            )
        }
    }

    /// Every stored Flow's home by Flow id; an unassigned Flow has no entry.
    func flowHomes() async throws(MCPToolFailure) -> [String: HomeID] {
        guard let flows = try await require().flowRepository else { throw Self.notRunning }
        do {
            return try await Dictionary(
                flows.allFlows().compactMap { flow in flow.homeID.map { (flow.id.description, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
        } catch {
            throw MCPToolFailure("Could not read the Flows: \(error)")
        }
    }
}

extension MCPTools {
    /// `runtime_status`'s `homes` (ADR 0041 §8): every cached home with the counts the runtime keeps.
    static func homesJSON(_ homes: [HomeStatus]) -> JSONValue {
        .array(homes.map { home in
            [
                "id": .string(home.id.rawValue), "name": .string(home.name), "selected": .bool(home.isSelected),
                "primary": .bool(home.isPrimary), "missing": .bool(home.isRemoved),
                "shared": home.isAdministrator.map { .bool(!$0) } ?? .null,
                "devices": .number(Double(home.deviceCount)), "flows": .number(Double(home.flowCount)),
                "enabled_flows": .number(Double(home.enabledFlowCount)),
            ]
        })
    }
}
