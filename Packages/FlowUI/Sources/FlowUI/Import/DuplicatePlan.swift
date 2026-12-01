// DuplicatePlan — "Duplicate to home…" (D-159, ADR 0041 §6) on the import sheet: the source Flow becomes a
// `FlowDocument` in memory (device refs, no redaction: nothing leaves the Mac and no file is written), the import
// plan maps it into the target home, a Webhook trigger gets a new path checked against every home, and Send to Flow
// targets the target home lacks are flagged. UIKit-free; tested by `swift test`.

import DeviceKit
import FlowEngine
import FlowFormat
import Foundation

/// What the import sheet adds when it duplicates a Flow into another home.
public struct DuplicateTarget: Sendable, Hashable {
    /// One Webhook trigger's new path (ADR 0041 §3: paths are one namespace for every home).
    public struct PathRow: Sendable, Hashable, Identifiable {
        public var action: Slug
        public var name: String
        public var path: String

        public var id: Slug {
            action
        }
    }

    public var home: HomeID
    public var homeName: String
    public var paths: [PathRow]
    /// The Webhook paths of every other Flow, in any home (enabled or not), by Flow.
    public var otherPaths: [FlowID: [String]]
    /// Send to Flow targets with no Flow of that slug in the target home, in action order.
    public var missingTargets: [String]

    /// The suggested new path: `<path>-<home slug>` (the home's name through `Slug`).
    public static func suggestedPath(_ path: String, homeName: String) -> String {
        "\(path)-\(Slug.derive(from: homeName).rawValue)"
    }

    /// The paths the copy may not use: every other Flow's, except the Flow a Replace saves over (its path goes).
    public func takenPaths(replacing: FlowID?) -> Set<String> {
        Set(otherPaths.filter { $0.key != replacing }.flatMap(\.value))
    }

    /// The field's message for `row`, `nil` when the path can be used.
    public func problem(for row: PathRow, replacing: FlowID?) -> String? {
        Self.problem(
            path: row.path, taken: takenPaths(replacing: replacing),
            others: paths.filter { $0.action != row.action }.map(\.path)
        )
    }

    static func problem(path: String, taken: Set<String>, others: [String] = []) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return "Enter a path."
        }
        if !trimmed.unicodeScalars.allSatisfy(isPathScalar) {
            return "Use only letters, digits and - _ . ~ /."
        }
        if taken.contains(trimmed) || others.contains(trimmed) {
            return "Another Flow already uses /hooks/\(trimmed). Paths are shared by every home."
        }
        return nil
    }

    private static func isPathScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a" ... "z", "A" ... "Z", "0" ... "9", "-", "_", ".", "~", "/": true
        default: false
        }
    }

    /// Whether any path row has a problem (Duplicate stays disabled).
    public func hasPathProblem(replacing: FlowID?) -> Bool {
        paths.contains { problem(for: $0, replacing: replacing) != nil }
    }

    /// The warning line for a missing target: "Beach House has no Flow `notify_all`."
    public func missingTargetLine(_ slug: String) -> String {
        "\(homeName) has no Flow `\(slug)`. The step stays as it is and is flagged after saving."
    }

    /// The copy as it is saved: in the target home, with the new Webhook paths.
    func apply(to flow: inout Flow) {
        flow.homeID = home
        for row in paths {
            guard let index = flow.actions.firstIndex(where: { $0.slug == row.action }) else { continue }
            flow.actions[index].config["path"] = .string(row.path.trimmingCharacters(in: .whitespaces))
        }
    }
}

public extension FlowImportPlan {
    /// The plan "Duplicate to home…" shows (D-159): `source` mapped into `target`.
    ///
    /// - Parameters:
    ///   - hubDevices: every device the hub knows (the source's devices are looked up here; the target's are those
    ///     whose home is `home`).
    ///   - library: every stored Flow of every home (slug conflict in the target home, Send to Flow targets, Webhook
    ///     paths).
    static func duplicate(
        _ source: Flow, to target: HomeRef, hubDevices: [Device], library: [Flow], credentialNames: [String]
    ) throws -> FlowImportPlan {
        let home = target.id
        let homeName = target.name
        let refs = DuplicateRefs(flow: source, devices: hubDevices)
        let document = try FlowExporter.document(from: source) { refs.ref(for: $0) }
        let targetDevices = hubDevices.filter { $0.home?.id == home }
        let targetFlows = library.filter { $0.homeID == home }
        let existing = targetFlows.first { $0.slug == source.slug }
        var plan = FlowImportPlan(
            document: document, devices: targetDevices, credentialNames: credentialNames, existing: existing,
            sources: refs.sources
        )
        let paths = source.actions.compactMap { action -> DuplicateTarget.PathRow? in
            guard action.type == .webhook, let path = action.config["path"]?.stringValue, !path.isEmpty else {
                return nil
            }
            return DuplicateTarget.PathRow(
                action: action.slug, name: action.name,
                path: DuplicateTarget.suggestedPath(path, homeName: homeName)
            )
        }
        let targetSlugs = Set(targetFlows.map(\.slug.rawValue))
        var missing: [String] = []
        for action in source.actions where action.type == .sendToFlow {
            guard let target = action.config["target_flow"]?.stringValue, !target.isEmpty,
                  !Template.containsExpression(target), target != source.slug.rawValue,
                  !targetSlugs.contains(target), !missing.contains(target)
            else { continue }
            missing.append(target)
        }
        var otherPaths: [FlowID: [String]] = [:]
        for flow in library where !flow.webhookPaths.isEmpty {
            otherPaths[flow.id] = flow.webhookPaths
        }
        plan.duplicate = DuplicateTarget(
            home: home, homeName: homeName, paths: paths, otherPaths: otherPaths, missingTargets: missing
        )
        return plan
    }

    /// Edits one Webhook path field.
    mutating func setWebhookPath(_ path: String, for action: Slug) {
        guard var duplicate, let index = duplicate.paths.firstIndex(where: { $0.action == action }) else { return }
        duplicate.paths[index].path = path
        self.duplicate = duplicate
    }
}

/// Device refs for a Duplicate: one per device the source names, from the hub's devices (the same symbolic refs
/// an export makes), and a placeholder ref for a device the hub no longer knows, so the copy can still be mapped.
struct DuplicateRefs {
    private var byID: [String: (ref: Slug, device: FlowDocument.DeviceRef)] = [:]
    /// The source device of each ref, for the D-159 exact match.
    private(set) var sources: [Slug: Device] = [:]

    init(flow: Flow, devices: [Device]) {
        var taken: Set<Slug> = []
        let known = Dictionary(devices.map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
        for use in flow.deviceUses where byID[use.deviceID] == nil {
            if let device = known[use.deviceID] {
                let ref = Slug.derive(from: device.name).uniqued(against: taken)
                taken.insert(ref)
                let hint = [device.room, device.name].compactMap(\.self).joined(separator: " · ")
                byID[use.deviceID] = (ref, FlowDocument.DeviceRef(
                    type: device.type.rawValue, capabilities: device.capabilities.map(\.stringValue), hint: hint
                ))
                sources[ref] = device
            } else {
                let ref = Slug.derive(from: "device").uniqued(against: taken)
                taken.insert(ref)
                byID[use.deviceID] = (ref, FlowDocument.DeviceRef(type: "unknown", capabilities: [], hint: ""))
            }
        }
    }

    func ref(for id: String) -> (ref: Slug, device: FlowDocument.DeviceRef)? {
        byID[id]
    }
}
