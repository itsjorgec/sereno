// MCPTools+CapabilityAliases — `list_capability_aliases` and `create_or_update_capability_alias` (ADR 0044 §5, §6).
// New aliases are allowed; an alias an enabled Flow uses, or a Writable one, is never changed here; Writable is never
// turned on; nothing is deleted. Saves go through `AppRuntime.saveCapabilityAlias(_:)`, the pane's own save.

import DeviceKit
import FlowEngine
import FlowFormat
import FlowStore
import Foundation

extension MCPTools {
    static func listCapabilityAliases(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "list_capability_aliases",
            title: "List capability aliases",
            description: """
            The owner's names for vendor characteristics (custom(<UUID>) capabilities), global to every home: \
            aliases as entries of a sereno.capability_aliases document (characteristic, name, unit, kind, treat_as, \
            hidden) plus slug, writable (the stored value), device_count and used_by_enabled_flows ([{ id, slug, \
            name }]: an alias they use cannot be changed over MCP); and unnamed, the custom characteristics devices \
            report that no alias names (characteristic, slug, homekit_name, device_count). Never invent a UUID.
            """,
            inputSchema: MCPTool.schema(),
            handler: { _ throws(MCPToolFailure) in
                let runtime = try source.require()
                let devices = try await source.hub().devices()
                let enabled = try await enabledFlows(source)
                let listings: [CapabilityAliasListing]
                let document: CapabilityAliasesDocument
                do {
                    listings = try await runtime.capabilityAliases()
                    document = try await runtime.capabilityAliasesDocument()
                } catch {
                    throw MCPToolFailure("Could not read the capability aliases: \(error)")
                }
                let byCharacteristic = Dictionary(
                    listings.map { ($0.alias.characteristic, $0) }, uniquingKeysWith: { first, _ in first }
                )
                var aliases: [JSONValue] = []
                for entry in document.aliases {
                    guard var json = try? aliasEntryJSON(entry).objectValue else { continue }
                    let listing = byCharacteristic[entry.characteristic]
                    let users = MCPAliasUsage.flows(
                        using: entry.characteristic, alias: listing?.alias, devices: devices, flows: enabled
                    )
                    json["slug"] = .string(Capability.custom(entry.characteristic).stringValue)
                    json["writable"] = .bool(listing?.alias.writable ?? false)
                    json["device_count"] = .number(Double(listing?.deviceCount ?? 0))
                    json["used_by_enabled_flows"] = .array(users.map(flowReference))
                    aliases.append(.object(json))
                }
                return [
                    "aliases": .array(aliases),
                    "unnamed": .array(unnamed(devices: devices, named: Set(byCharacteristic.keys))),
                ]
            }
        )
    }

    static func createOrUpdateCapabilityAlias(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "create_or_update_capability_alias",
            title: "Save a capability alias",
            description: """
            Names one vendor characteristic: alias is one entry of a sereno.capability_aliases document \
            ({ characteristic, name, unit?, kind ({"toggle": {}}, {"number": {min?, max?, step?}}, {"text": {}} or \
            {"list": {"<raw>": "<label>"}}), treat_as (a standard slug or null), writable, hidden }). Checked like a \
            pasted file. A new alias is saved with Writable off (writable in the input is ignored; the user turns it \
            on in the app). Changing an alias that an enabled Flow uses, or one that is Writable, is refused; ask \
            the user to change it in Settings › Custom capabilities. Nothing is deleted. Returns characteristic, \
            slug, created, changed, writable (false) and warnings.
            """,
            inputSchema: MCPTool.schema([
                "alias": MCPTool.property("object", "One entry of a sereno.capability_aliases document."),
            ], required: ["alias"]),
            handler: { arguments throws(MCPToolFailure) in
                guard let entry = try arguments.object("alias") else { throw MCPToolFailure("alias is required.") }
                return try await saveAlias(entry, source: source)
            }
        )
    }

    private static func saveAlias(
        _ object: [String: JSONValue], source: MCPRuntimeSource
    ) async throws(MCPToolFailure) -> JSONValue {
        let wrapped: JSONValue = [
            "format": .string(CapabilityAliasesDocument.formatIdentifier),
            "format_version": .number(Double(CapabilityAliasesDocument.formatVersion)),
            "aliases": [.object(object)],
        ]
        let validation = CapabilityAliasesValidator.validate(data: Data(wrapped.description.utf8))
        let rename = { (path: String) in path.replacingOccurrences(of: "aliases[0]", with: "alias") }
        guard validation.isValid, let entry = validation.document?.aliases.first else {
            let lines = validation.errors.map { "- \(rename($0.path)): \($0.message)" }
            throw MCPToolFailure(
                "The alias has errors; nothing was saved:\n" + lines.joined(separator: "\n"),
                details: ["issues": .array(validation.errors.map { issue in
                    ["severity": "error", "path": .string(rename(issue.path)), "message": .string(issue.message)]
                })]
            )
        }
        let warnings = validation.issues.filter { $0.severity == .warning }.map { JSONValue.string($0.message) }
        let runtime = try source.require()
        let alias: CapabilityAlias
        let stored: CapabilityAlias?
        do {
            alias = try CapabilityAliasMapping.normalized(CapabilityAliasMapping.alias(from: entry))
            stored = try await runtime.capabilityAliases().first { $0.alias.characteristic == alias.characteristic }?
                .alias
        } catch {
            throw MCPToolFailure("The alias cannot be saved: \(error)")
        }
        let slug = Capability.custom(alias.characteristic).stringValue
        if let stored {
            var comparable = CapabilityAliasMapping.normalized(stored)
            comparable.writable = false
            if comparable == alias {
                return aliasResult(alias, created: false, changed: false, warnings: warnings)
            }
            guard !stored.writable else {
                throw MCPToolFailure(
                    "The alias for \(slug) is Writable, so it can be changed only in the app (Settings › Custom "
                        + "capabilities). Nothing was saved."
                )
            }
            let users = try await MCPAliasUsage.flows(
                using: alias.characteristic, alias: stored, devices: source.hub().devices(),
                flows: enabledFlows(source)
            )
            if !users.isEmpty {
                let names = users.map { "\"\($0.name)\"" }.joined(separator: ", ")
                throw MCPToolFailure(
                    "The alias for \(slug) is used by the enabled Flows \(names); ask the user to change it in "
                        + "Settings › Custom capabilities, or to disable those Flows first. Nothing was saved.",
                    details: ["used_by_enabled_flows": .array(users.map(flowReference))]
                )
            }
        }
        do {
            try await runtime.saveCapabilityAlias(alias)
        } catch {
            throw MCPToolFailure("The alias cannot be saved: \(error)")
        }
        return aliasResult(alias, created: stored == nil, changed: true, warnings: warnings)
    }

    private static func aliasResult(
        _ alias: CapabilityAlias, created: Bool, changed: Bool, warnings: [JSONValue]
    ) -> JSONValue {
        [
            "characteristic": .string(alias.characteristic),
            "slug": .string(Capability.custom(alias.characteristic).stringValue),
            "created": .bool(created), "changed": .bool(changed), "writable": false, "warnings": .array(warnings),
        ]
    }

    /// An alias entry as the document writes it, without `writable` (the listing adds the stored value).
    private static func aliasEntryJSON(_ entry: CapabilityAliasesDocument.Alias) throws -> JSONValue {
        let document = CapabilityAliasesDocument(aliases: [entry])
        let json = try JSONDecoder().decode(JSONValue.self, from: CapabilityAliasesDocument.encode(document))
        guard var object = json["aliases"]?[0]?.objectValue else { return .null }
        object["writable"] = nil
        return .object(object)
    }

    /// The custom characteristics devices report with no alias, by characteristic.
    private static func unnamed(devices: [Device], named: Set<String>) -> [JSONValue] {
        var counts: [String: Int] = [:]
        var homeKitNames: [String: String] = [:]
        for device in devices {
            for capability in device.capabilities {
                guard case let .custom(raw) = capability else { continue }
                let characteristic = CapabilityAlias.canonical(raw)
                guard !named.contains(characteristic) else { continue }
                counts[characteristic, default: 0] += 1
                if homeKitNames[characteristic] == nil, let name = device.capabilityNames[capability.stringValue] {
                    homeKitNames[characteristic] = name
                }
            }
        }
        return counts.keys.sorted().map { characteristic in
            [
                "characteristic": .string(characteristic),
                "slug": .string(Capability.custom(characteristic).stringValue),
                "homekit_name": .optional(homeKitNames[characteristic]),
                "device_count": .number(Double(counts[characteristic] ?? 0)),
            ]
        }
    }

    private static func flowReference(_ flow: Flow) -> JSONValue {
        ["id": .string(flow.id.description), "slug": .string(flow.slug.rawValue), "name": .string(flow.name)]
    }

    /// Every enabled Flow, of every home: aliases are global.
    private static func enabledFlows(_ source: MCPRuntimeSource) async throws(MCPToolFailure) -> [Flow] {
        guard let flows = try await source.require().flowRepository else { throw MCPRuntimeSource.notRunning }
        do {
            return try await flows.allFlows().filter(\.enabled)
        } catch {
            throw MCPToolFailure("Could not read the Flows: \(error)")
        }
    }
}

/// Which Flows use a capability alias (ADR 0044 §6): a Flow uses the alias of a characteristic when any string in
/// any action's config contains `custom(<UUID>)` (any case), or, for a treated alias, when a Device Event or Device
/// Action names the treated slug on a device (by id, in `device_ids`, or `"any"`) that has that capability only
/// through this alias (ADR 0037 §2).
enum MCPAliasUsage {
    static func flows(using characteristic: String, alias: CapabilityAlias?, devices: [Device], flows: [Flow])
        -> [Flow]
    {
        let custom = Capability.custom(CapabilityAlias.canonical(characteristic))
        let needle = custom.stringValue.lowercased()
        var throughAlias: Set<String> = []
        var treated: Capability?
        if let treatAs = alias?.treatAs {
            treated = treatAs
            throughAlias = Set(devices.filter { $0.aliasedCapabilities[treatAs] == custom }.map(\.id.rawValue))
        }
        let using = flows.filter { flow in
            flow.actions.contains { action in
                if mentions(.object(action.config), needle) {
                    return true
                }
                guard let treated, !throughAlias.isEmpty,
                      action.type == .deviceEvent || action.type == .deviceAction,
                      action.config["capability"]?.stringValue == treated.stringValue else { return false }
                var targets = [action.config["device_id"]?.stringValue].compactMap(\.self)
                if case let .array(list)? = action.config["device_ids"] {
                    targets += list.compactMap(\.stringValue)
                }
                return targets.contains { $0 == DeviceEventConfig.anyDevice || throughAlias.contains($0) }
            }
        }
        return using.sorted { ($0.name, $0.id.description) < ($1.name, $1.id.description) }
    }

    /// Whether any string (key or value) in `value` contains `needle`, ignoring case.
    private static func mentions(_ value: JSONValue, _ needle: String) -> Bool {
        switch value {
        case let .string(text): text.lowercased().contains(needle)
        case let .array(items): items.contains { mentions($0, needle) }
        case let .object(members): members
            .contains { $0.key.lowercased().contains(needle) || mentions($0.value, needle) }
        default: false
        }
    }
}
