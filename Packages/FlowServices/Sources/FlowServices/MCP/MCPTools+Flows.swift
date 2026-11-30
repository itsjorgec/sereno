// MCPTools+Flows — `list_flows`, `get_flow`, `validate_flow` and `create_or_update_flow` (ADR 0039 §4 tools 2 to
// 5). A Flow written here is saved DISABLED through `AppRuntime.importFlow(_:replacing:)`; nothing in this module
// turns a Flow on, runs it or removes it.

import DeviceKit
import FlowEngine
import FlowFormat
import FlowStore
import Foundation

extension MCPTools {
    static func listFlows(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "list_flows",
            title: "List Flows",
            description: """
            Every Flow with its health: id, slug, name, enabled, version, trigger type, last run (time and status), \
            runs and failures in the last 24 hours, and trigger issues (a trigger the app could not register). \
            Sorted by name.
            """,
            inputSchema: MCPTool.schema(),
            handler: { _ throws(MCPToolFailure) in
                let runtime = try source.require()
                guard let database = await runtime.database else { throw MCPRuntimeSource.notRunning }
                let rows: [FlowHealthRow]
                do {
                    rows = try await RunViewsRepository(database: database).flows()
                } catch {
                    throw MCPToolFailure("Could not read the Flows: \(error)")
                }
                let issues = await runtime.status.triggerIssues
                return ["flows": .array(rows.map { row in flowJSON(row, issues: issues) })]
            }
        )
    }

    private static func flowJSON(_ row: FlowHealthRow, issues: [TriggerIssue]) -> JSONValue {
        let own = issues.filter { $0.flowID.description == row.id }.map { issue -> JSONValue in
            ["action_slug": .string(issue.actionSlug), "message": .string(issue.message)]
        }
        return [
            "id": .string(row.id), "slug": .string(row.slug), "name": .string(row.name), "enabled": .bool(row.enabled),
            "version": .number(Double(row.version)), "trigger_type": .optional(row.triggerType),
            "last_run_at": .optional(row.lastRunAt), "last_run_status": .optional(row.lastRunStatus),
            "runs_24h": .number(Double(row.runs24h)), "failures_24h": .number(Double(row.failures24h)),
            "trigger_issues": .array(own),
        ]
    }

    static func getFlow(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "get_flow",
            title: "Get a Flow",
            description: """
            One Flow as a sereno.flow document you can edit and send back to create_or_update_flow, with device ids \
            replaced by $device.<ref> references and secret-looking values masked, plus device_map ({ ref: device id \
            }) for every ref, enabled and version. Pass exactly one of slug or id.
            """,
            inputSchema: MCPTool.schema([
                "slug": MCPTool.property("string", "The Flow's slug."),
                "id": MCPTool.property("string", "The Flow's id."),
            ]),
            handler: { arguments throws(MCPToolFailure) in
                let slug = try arguments.string("slug")
                let id = try arguments.string("id")
                guard (slug == nil) != (id == nil) else { throw MCPToolFailure("Pass exactly one of slug or id.") }
                let runtime = try source.require()
                guard let flows = await runtime.flowRepository, let secrets = await runtime.secretStore else {
                    throw MCPRuntimeSource.notRunning
                }
                let devices = try await source.hub().devices()
                do {
                    let flow: Flow? = if let slug {
                        try await Slug(rawValue: slug).asyncFlatMap { try await flows.flow(slug: $0) }
                    } else {
                        try await id.flatMap(UUID.init(uuidString:))
                            .asyncFlatMap { try await flows.flow(id: FlowID(uuid: $0)) }
                    }
                    guard let flow
                    else {
                        throw MCPToolFailure("No Flow with \(slug.map { "slug \"\($0)\"" } ?? "id \"\(id ?? "")\"").")
                    }
                    let names = try await Set(secrets.names())
                    let document = try SecretRedactor(referenceNames: names)
                        .redact(SymbolicFlowExport(devices: devices).document(from: flow))
                    let table = deviceRefTable(devices)
                    var map: [String: JSONValue] = [:]
                    for ref in document.deviceRefs?.keys.sorted() ?? [] {
                        if let deviceID = table[ref] {
                            map[ref.rawValue] = .string(deviceID)
                        }
                    }
                    return try [
                        "document": documentJSON(document), "device_map": .object(map),
                        "enabled": .bool(flow.enabled), "version": .number(Double(flow.version)),
                    ]
                } catch let failure as MCPToolFailure {
                    throw failure
                } catch {
                    throw MCPToolFailure("Could not export the Flow: \(error)")
                }
            }
        )
    }

    /// `$device.<ref>` → device id, derived exactly as `SymbolicFlowExport` derives its refs (device-name slug, made
    /// unique in device-id order), so `get_flow`'s `device_map` names the devices its document refers to.
    static func deviceRefTable(_ devices: [Device]) -> [Slug: String] {
        var taken: Set<Slug> = []
        var table: [Slug: String] = [:]
        for device in devices.sorted(by: { $0.id.rawValue < $1.id.rawValue }) {
            let ref = Slug.derive(from: device.name).uniqued(against: taken)
            taken.insert(ref)
            table[ref] = device.id.rawValue
        }
        return table
    }

    /// The document as JSON, the same bytes an export writes.
    static func documentJSON(_ document: FlowDocument) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: FlowFormat.encode(document))
    }

    static func validateFlow(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "validate_flow",
            title: "Validate a Flow",
            description: """
            The app's own findings for a sereno.flow document, saving nothing: ok (no error) and issues (severity, \
            path, message). A ref missing from device_map is a warning; a mapped id Sereno does not know is an error.
            """,
            inputSchema: MCPTool.schema([
                "document": MCPTool.property("object", "A sereno.flow document."),
                "device_map": MCPTool.stringMap("Optional { ref: device id } for the document's $device.<ref> refs."),
            ], required: ["document"]),
            handler: { arguments throws(MCPToolFailure) in
                guard let document = try arguments.object("document") else {
                    throw MCPToolFailure("document is required.")
                }
                let map = try arguments.deviceMap("device_map") ?? [:]
                let check = try await MCPFlowCheck(document: document, map: map, devices: source.hub().devices())
                return ["ok": .bool(!check.hasErrors), "issues": .array(check.issues.map(\.json))]
            }
        )
    }

    static func createOrUpdateFlow(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "create_or_update_flow",
            title: "Save a Flow (disabled)",
            description: """
            Saves a sereno.flow document as a DISABLED Flow; the user reviews it on the canvas and enables it in the \
            app. device_map maps every $device.<ref> to a device id from list_devices (may be empty when there are \
            no refs). A slug already stored needs replace_slug naming the Flow to replace; an enabled Flow cannot be \
            replaced (the user disables it first). Returns id, slug, name, enabled (always false) and warnings.
            """,
            inputSchema: MCPTool.schema([
                "document": MCPTool.property("object", "A sereno.flow document."),
                "device_map": MCPTool.stringMap("{ ref: device id } for every $device.<ref> in the document."),
                "replace_slug": MCPTool.property("string", "The slug of the stored, disabled Flow to replace."),
            ], required: ["document", "device_map"]),
            handler: { arguments throws(MCPToolFailure) in
                guard let document = try arguments.object("document") else {
                    throw MCPToolFailure("document is required.")
                }
                guard let map = try arguments.deviceMap("device_map") else {
                    throw MCPToolFailure("device_map is required ({} when the document has no device refs).")
                }
                let replaceSlug = try arguments.string("replace_slug")
                let devices = try await source.hub().devices()
                let check = MCPFlowCheck(document: document, map: map, devices: devices)
                return try await save(check, map: map, replaceSlug: replaceSlug, devices: devices, source: source)
            }
        )
    }

    private static func save(
        _ check: MCPFlowCheck,
        map: [Slug: String],
        replaceSlug: String?,
        devices: [Device],
        source: MCPRuntimeSource
    ) async throws(MCPToolFailure) -> JSONValue {
        guard !check.hasErrors, let document = check.document else {
            let errors = check.issues.filter { $0.severity == "error" }
            let lines = errors.map { "- \($0.path.isEmpty ? "document" : $0.path): \($0.message)" }
            throw MCPToolFailure(
                "The document has errors; nothing was saved:\n" + lines.joined(separator: "\n"),
                details: ["issues": .array(errors.map(\.json))]
            )
        }
        if !check.unmapped.isEmpty {
            let entries: [JSONValue] = check.unmapped.map { ref in
                [
                    "ref": .string(ref.rawValue),
                    "candidates": .array(candidates(for: document.deviceRefs?[ref], in: devices)),
                ]
            }
            let refs = check.unmapped.map(\.rawValue).joined(separator: ", ")
            throw MCPToolFailure(
                "These device refs are not in device_map: \(refs). Candidates: "
                    + JSONValue.array(entries).description,
                details: ["unmapped": .array(entries)]
            )
        }
        let runtime = try source.require()
        guard let flows = await runtime.flowRepository else { throw MCPRuntimeSource.notRunning }
        do {
            var replacing: Flow?
            if let replaceSlug {
                guard let target = try await Slug(rawValue: replaceSlug)
                    .asyncFlatMap({ try await flows.flow(slug: $0) })
                else { throw MCPToolFailure("No Flow with slug \"\(replaceSlug)\" to replace.") }
                guard !target.enabled else {
                    throw MCPToolFailure("The Flow \"\(replaceSlug)\" is enabled; disable it in the app first.")
                }
                replacing = target
            } else if try await flows.flow(slug: document.flow.slug) != nil {
                throw MCPToolFailure(
                    "A Flow with this slug exists; pass replace_slug to replace it, or change the slug."
                )
            }
            let flow = try FlowImporter.flow(from: document, mapping: DeviceMapping(devices: map))
            let saved = try await runtime.importFlow(flow, replacing: replacing?.id)
            await runtime.announceFlowsChanged([saved.id])
            let warnings = check.issues.filter { $0.severity == "warning" }.map { JSONValue.string($0.message) }
            return [
                "id": .string(saved.id.description), "slug": .string(saved.slug.rawValue),
                "name": .string(saved.name), "enabled": .bool(saved.enabled), "warnings": .array(warnings),
            ]
        } catch let failure as MCPToolFailure {
            throw failure
        } catch {
            throw MCPToolFailure("Could not save the Flow: \(error)")
        }
    }

    /// Up to five devices for an unmapped ref, ranked as the import sheet ranks them (`ImportDeviceRow`): the
    /// same type with every capability, then the same type, then the rest; each group by room, then name.
    static func candidates(for ref: FlowDocument.DeviceRef?, in devices: [Device]) -> [JSONValue] {
        let type = ref?.type ?? ""
        let needed = Set(ref?.capabilities ?? [])
        let sameType = devices.filter { $0.type.rawValue == type }
        let exact = sameType.filter { needed.isSubset(of: $0.capabilities.map(\.stringValue)) }
        let typeOnly = sameType.filter { candidate in !exact.contains { $0.id == candidate.id } }
        let rest = devices.filter { $0.type.rawValue != type }
        let ranked = byRoomThenName(exact) + byRoomThenName(typeOnly) + byRoomThenName(rest)
        return ranked.prefix(5).map { device in
            [
                "id": .string(device.id.rawValue), "name": .string(device.name), "room": .optional(device.room),
                "type": .string(device.type.rawValue),
            ]
        }
    }
}

/// `validate_flow`'s findings, shared with `create_or_update_flow` (ADR 0039 §4 tools 4 and 5).
struct MCPFlowCheck: Sendable {
    struct Issue: Sendable, Hashable {
        var severity: String
        var path: String
        var message: String

        var json: JSONValue {
            ["severity": .string(severity), "path": .string(path), "message": .string(message)]
        }
    }

    /// The decoded document, `nil` when it does not decode.
    var document: FlowDocument?
    var issues: [Issue] = []
    /// Refs the document uses that the map does not name, sorted.
    var unmapped: [Slug] = []

    var hasErrors: Bool {
        issues.contains { $0.severity == "error" }
    }

    /// Decodes (one `error` with an empty path on failure), checks the app version, runs `FlowValidator`, checks
    /// every ref against `map` and the hub's `devices`, then, when nothing failed, a dry `FlowImporter` build.
    init(document object: [String: JSONValue], map: [Slug: String], devices: [Device]) {
        let document: FlowDocument
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            document = try FlowFormat.decode(encoder.encode(JSONValue.object(object)))
        } catch {
            issues = [Issue(severity: "error", path: "", message: String(describing: error))]
            return
        }
        self.document = document
        do {
            try FlowImporter.checkAppVersion(document)
        } catch {
            issues.append(Issue(severity: "error", path: "requires.app_min_version", message: error.description))
        }
        issues += FlowValidator.validate(document).map { issue in
            Issue(
                severity: issue.severity == .error ? "error" : "warning",
                path: Self.path(for: issue),
                message: issue.message
            )
        }
        let known = Set(devices.map(\.id.rawValue))
        let refs = document.actions
            .reduce(into: Set<Slug>()) { $0.formUnion(DeviceReference.referenced(in: $1.config)) }
        for ref in refs.sorted() {
            let path = "device_map.\(ref.rawValue)"
            if let id = map[ref] {
                if !known.contains(id) {
                    issues.append(Issue(
                        severity: "error",
                        path: path,
                        message: "No device with id \"\(id)\" is known to Sereno."
                    ))
                }
            } else {
                unmapped.append(ref)
                issues.append(Issue(
                    severity: "warning",
                    path: path,
                    message: "unmapped: $device.\(ref.rawValue) has no device in device_map."
                ))
            }
        }
        guard !hasErrors else { return }
        do {
            _ = try FlowImporter.flow(from: document, mapping: DeviceMapping(devices: map))
        } catch {
            issues.append(Issue(severity: "error", path: "document", message: String(describing: error)))
        }
    }

    /// `actions.<slug>.<field>`, `actions.<slug>`, `edges.<from>-><to>` or `flow` (`DocumentReport`'s paths).
    static func path(for issue: FlowIssue) -> String {
        if let edge = issue.edge {
            return "edges.\(edge.from.rawValue)->\(edge.to.rawValue)"
        }
        guard let action = issue.action else { return "flow" }
        guard let field = issue.field, !field.isEmpty else { return "actions.\(action.rawValue)" }
        return "actions.\(action.rawValue).\(field)"
    }
}

extension Optional {
    /// `map` with an async throwing transform that may itself answer `nil`.
    func asyncFlatMap<T>(_ transform: (Wrapped) async throws -> T?) async rethrows -> T? {
        guard let self else { return nil }
        return try await transform(self)
    }
}
