// ImportPlan — what the import sheet shows for one file or pasted document (PRD §10, ADR 0029 §1, D-39, D-127): a
// `sereno.flow` goes decode → validate → device rows ranked by type and capabilities → credential rows
// present/missing → a diff when the slug exists; a `sereno.dashboard` goes to `DashboardImportPlan`; a backup gets a
// notice. UIKit-free; tested by `swift test`.

import DeviceKit
import FlowEngine
import FlowFormat
import Foundation

/// The outcome of reading an import file.
public enum ImportPlan: Sendable, Hashable {
    /// A Flow document, ready for the mapping sheet.
    case flow(FlowImportPlan)
    /// A dashboard document (D-127).
    case dashboard(DashboardImportPlan)
    /// A Sereno backup (ADR 0029 §2); restoring one arrives in a later release.
    case backup(flowCount: Int)

    /// The `format` of a backup document (ADR 0029 §2). Matched on the raw JSON so this file does not depend on
    /// the backup type.
    public static let backupFormat = "sereno.backup"
    /// Files larger than this are refused before decoding (a `.flow.json` of 500 actions is ~250 KB).
    public static let maxFileBytes = 10 * 1024 * 1024

    /// Reads `data` as a backup, a dashboard (by its `format`, D-127) or a `.flow.json`.
    ///
    /// - Parameters:
    ///   - devices: the hub's devices, ranked per device ref.
    ///   - credentialNames: the Keychain's credential names (never values).
    ///   - dashboards: the stored dashboards and user tables a dashboard document is checked against.
    ///   - existing: the stored Flow with a slug, for the conflict section.
    ///   - commands: the runtime's live command catalog, for the Run Command findings (warnings, ADR 0042 §10).
    /// - Throws: `FlowFormatError` for a file that is not a readable `.flow.json` or needs a newer Sereno
    ///   (`requiresNewerApp`); ``ImportFileError/tooLarge``; ``ImportFileError/unreadableDashboard(_:)``.
    public static func make(
        data: Data,
        devices: [Device],
        credentialNames: [String],
        dashboards: DashboardImportContext = DashboardImportContext(),
        commands: CommandCatalogSnapshot? = nil,
        existing: (Slug) -> Flow?
    ) throws -> ImportPlan {
        guard data.count <= maxFileBytes else { throw ImportFileError.tooLarge }
        if let count = backupFlowCount(data) {
            return .backup(flowCount: count)
        }
        if format(of: data) == DashboardExportDocument.formatIdentifier {
            return try .dashboard(DashboardImportPlan(data: data, context: dashboards))
        }
        let document = try FlowFormat.decode(data)
        // A file that needs a newer Sereno is refused before the mapping sheet (ADR 0034 §8).
        try FlowImporter.checkAppVersion(document)
        return .flow(FlowImportPlan(
            document: document,
            devices: devices,
            credentialNames: credentialNames,
            existing: existing(document.flow.slug),
            commands: commands
        ))
    }

    /// The number of Flows when `data` is a JSON object whose `format` is `sereno.backup`; `nil` otherwise.
    static func backupFlowCount(_ data: Data) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == backupFormat
        else { return nil }
        return (object["flows"] as? [Any])?.count ?? 0
    }

    /// The `format` of a JSON object, or `nil` for anything else.
    public static func format(of data: Data) -> String? {
        guard data.count <= maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object["format"] as? String
    }

    /// The `dashboard.slug` of a dashboard document, when it is a valid slug (the app loads the stored dashboard
    /// with it before the plan is made).
    public static func dashboardSlug(in data: Data) -> Slug? {
        guard data.count <= maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dashboard = object["dashboard"] as? [String: Any],
              let raw = dashboard["slug"] as? String
        else { return nil }
        return Slug(rawValue: raw)
    }

    /// The Flow plan, or `nil` for a dashboard or a backup.
    public var flowPlan: FlowImportPlan? {
        if case let .flow(plan) = self {
            return plan
        }
        return nil
    }

    /// The dashboard plan, or `nil` for a Flow or a backup.
    public var dashboardPlan: DashboardImportPlan? {
        if case let .dashboard(plan) = self {
            return plan
        }
        return nil
    }

    /// Whether a dropped or picked URL looks like something Import reads (`.json`, which covers `.flow.json`).
    public static func accepts(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "json"
    }

    /// Whether clipboard bytes are a whole `sereno.flow` document rather than a canvas fragment (D-122, D-09): a
    /// JSON object whose `format` is the Flow format and that has a `flow` header. Decoding is left to the sheet, so a
    /// document with a misspelt key gets its message instead of silence; a fragment (no `flow`), a backup, a
    /// dashboard or plain text is `false`.
    public static func isFlowDocument(_ data: Data) -> Bool {
        guard data.count <= maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return object["format"] as? String == FlowFormat.formatIdentifier && object["flow"] is [String: Any]
    }

    /// Whether clipboard bytes are a whole `sereno.dashboard` document (D-127, as ``isFlowDocument(_:)`` for Flows):
    /// a JSON object whose `format` is the dashboard format and that has a `dashboard` object. Decoding is left to
    /// the sheet, so a broken document gets its message; anything else is `false`.
    public static func isDashboardDocument(_ data: Data) -> Bool {
        guard data.count <= maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return object["format"] as? String == DashboardExportDocument.formatIdentifier
            && object["dashboard"] is [String: Any]
    }
}

/// Why an import file was refused before (or instead of) the sheet.
public enum ImportFileError: Error, Sendable, Hashable, CustomStringConvertible {
    case tooLarge
    /// A `sereno.dashboard` document that does not decode; the validator's first message.
    case unreadableDashboard(String)
    /// Import was asked for while the document has errors.
    case blocked

    public var description: String {
        switch self {
        case .tooLarge: "The file is larger than 10 MB."
        case let .unreadableDashboard(message): message
        case .blocked: "The document has errors; fix them in the file before importing."
        }
    }
}

/// The mapping sheet's state for one Flow document (PRD §10).
public struct FlowImportPlan: Sendable, Hashable {
    /// Replace the stored Flow with the same slug, or import beside it.
    public enum Resolution: String, Sendable, Hashable, CaseIterable {
        case replace
        case copy

        public var title: String {
            switch self {
            case .replace: "Replace"
            case .copy: "Import as copy"
            }
        }
    }

    /// A stored Flow with the document's slug, and what importing over it changes.
    public struct Conflict: Sendable, Hashable {
        public var existing: Flow
        public var diff: FlowDiff
    }

    public let document: FlowDocument
    /// Everything `FlowValidator` found, with the Run Command findings against `commands`; errors block the import.
    public let issues: [FlowIssue]
    /// The command catalog the plan was checked against (`nil`: none, so no Run Command findings).
    public let commands: CommandCatalogSnapshot?
    /// One per `device_refs` entry, by ref slug.
    public var deviceRows: [ImportDeviceRow]
    /// One per `credential_refs` name.
    public let credentialRows: [ImportCredentialRow]
    /// Present when a Flow with the document's slug is stored.
    public private(set) var conflict: Conflict?
    /// Only meaningful with a conflict; a new import is always a new Flow.
    public var resolution: Resolution = .copy
    /// "Duplicate to home…" (D-159): the target home, its Webhook paths and missing Send to Flow targets; `nil` for
    /// an import or a paste.
    public var duplicate: DuplicateTarget?

    /// `sources` (Duplicate to home only) are the source Flow's devices by ref: a row is pre-picked only when one
    /// target device has the same type, room name and device name (D-159), never by capabilities alone.
    /// `commands` is the runtime's live catalog: its findings are warnings that never block (ADR 0042 §10).
    public init(
        document: FlowDocument, devices: [Device], credentialNames: [String], existing: Flow?,
        sources: [Slug: Device]? = nil, commands: CommandCatalogSnapshot? = nil
    ) {
        self.document = document
        self.commands = commands
        issues = FlowValidator.validate(document, commands: commands)
        deviceRows = (document.deviceRefs ?? [:])
            .sorted { $0.key < $1.key }
            .map { ref, device in
                guard let sources else { return ImportDeviceRow(ref: ref, device: device, devices: devices) }
                return ImportDeviceRow(ref: ref, device: device, devices: devices, source: sources[ref])
            }
        let names = Set(credentialNames)
        credentialRows = (document.credentialRefs ?? []).map {
            ImportCredentialRow(name: $0.rawValue, present: names.contains($0.rawValue))
        }
        conflict = existing.map { Conflict(existing: $0, diff: FlowDiff()) }
        refreshDiff()
    }

    public var name: String {
        document.flow.name
    }

    public var errors: [FlowIssue] {
        issues.filter { $0.severity == .error }
    }

    /// The warnings for the Issues list. The Run Command catalog findings are left out: the "Commands" section
    /// lists them per command (D-168, ``commandUses``), so each shows once.
    public var warnings: [FlowIssue] {
        issues.filter { $0.severity == .warning && !FlowCommands.isCatalogFinding($0) }
    }

    /// The Run Command catalog findings (`command_unknown`, `command_not_ready`, the parameter checks); warnings.
    public var commandWarnings: [FlowIssue] {
        issues.filter(FlowCommands.isCatalogFinding)
    }

    /// One entry per distinct command against the plan's catalog: the import sheet's "Commands" section (D-168).
    public var commandUses: [FlowCommandUse] {
        FlowCommands.uses(in: document, catalog: commands)
    }

    /// Any validation error, or (Duplicate to home) a Webhook path that is empty, malformed or taken: the sheet
    /// lists them and Import stays disabled.
    public var blocked: Bool {
        !errors.isEmpty || duplicate?.hasPathProblem(replacing: replacingID) == true
    }

    /// The stored Flow a Replace saves over; `nil` for a copy or a new import.
    public var replacingID: FlowID? {
        resolution == .replace ? conflict?.existing.id : nil
    }

    /// The chosen devices by ref; unmapped refs are absent, so their `$device.<ref>` strings stay.
    public var mapping: DeviceMapping {
        DeviceMapping(devices: Dictionary(uniqueKeysWithValues: deviceRows.compactMap { row in
            row.selection.map { (row.ref, $0.rawValue) }
        }))
    }

    /// Chooses `device` (or "Leave unmapped" with `nil`) for `ref` and refreshes the diff.
    public mutating func select(_ device: DeviceID?, for ref: Slug) {
        guard let index = deviceRows.firstIndex(where: { $0.ref == ref }) else { return }
        deviceRows[index].selection = device
        refreshDiff()
    }

    /// The Flow to save: `FlowImporter` with the current mapping, under the replaced id when replacing.
    /// - Throws: `FlowFormatError.invalidDocument` when blocked.
    public func importedFlow() throws -> Flow {
        var flow = try FlowImporter.flow(from: document, mapping: mapping, flowID: replacingID ?? FlowID())
        if let duplicate {
            duplicate.apply(to: &flow)
        }
        return flow
    }

    /// The diff of the stored Flow against the document as currently mapped (so a mapped device id compares equal
    /// to the stored one). Built without validation, so a blocked document still shows its diff.
    private mutating func refreshDiff() {
        guard let existing = conflict?.existing else { return }
        let diff = FlowDiff.between(existing: existing, incoming: Self.unvalidatedFlow(document, mapping))
        conflict = Conflict(existing: existing, diff: diff)
    }

    static func unvalidatedFlow(_ document: FlowDocument, _ mapping: DeviceMapping) -> Flow {
        Flow(
            slug: document.flow.slug,
            name: document.flow.name,
            description: document.flow.description ?? "",
            enabled: false,
            tags: document.flow.tags ?? [],
            actions: document.actions.map { entry in
                Action(
                    slug: entry.slug,
                    type: entry.type,
                    name: entry.name,
                    config: entry.config.mapValues { resolving($0, mapping) },
                    position: entry.position,
                    notes: entry.notes ?? "",
                    enabled: entry.enabled ?? true
                )
            },
            edges: document.edges,
            returnAction: document.flow.returnAction
        )
    }

    private static func resolving(_ value: JSONValue, _ mapping: DeviceMapping) -> JSONValue {
        switch value {
        case .string:
            DeviceReference.ref(in: value).flatMap { mapping.devices[$0] }.map(JSONValue.string) ?? value
        case let .array(elements):
            .array(elements.map { resolving($0, mapping) })
        case let .object(members):
            .object(members.mapValues { resolving($0, mapping) })
        case .null, .bool, .number:
            value
        }
    }
}

/// One credential the document references.
public struct ImportCredentialRow: Sendable, Hashable, Identifiable {
    public var name: String
    /// A credential with this name exists in Credentials (the value is never read).
    public var present: Bool

    public var id: String {
        name
    }
}
