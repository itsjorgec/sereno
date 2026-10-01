// ImportText — the import sheet's strings that depend on data (counts, the diff summary), kept pure for tests.

import FlowEngine
import FlowFormat

enum ImportText {
    static let disabledNote = "Imported Flows start disabled."
    static let missingCredential = "Missing — add it in Credentials; the action will fail until then"
    static let presentCredential = "Available"
    static let leaveUnmapped = "Leave unmapped"

    static func backupMessage(flowCount: Int) -> String {
        let flows = flowCount == 1 ? "1 Flow" : "\(flowCount) Flows"
        return "This is a Sereno backup containing \(flows). Restoring a backup arrives in a later release."
    }

    static func conflictTitle(slug: Slug) -> String {
        "A Flow with slug `\(slug.rawValue)` exists"
    }

    static func importedMessage(name: String) -> String {
        "Imported '\(name)' (disabled)"
    }

    /// One short line per kind of change, e.g. "Actions: 2 added (wait, log) · 1 removed (tell)"; "No changes" when
    /// the diff is empty.
    static func diffSummary(_ diff: FlowDiff) -> [String] {
        guard !diff.isEmpty else { return ["No changes to actions, edges or details."] }
        var lines: [String] = []
        var actions: [String] = []
        if !diff.actionsAdded.isEmpty {
            actions.append("\(diff.actionsAdded.count) added (\(list(diff.actionsAdded.map(\.rawValue))))")
        }
        if !diff.actionsRemoved.isEmpty {
            actions.append("\(diff.actionsRemoved.count) removed (\(list(diff.actionsRemoved.map(\.rawValue))))")
        }
        if !diff.actionsChanged.isEmpty {
            actions.append("\(diff.actionsChanged.count) changed (\(list(diff.actionsChanged.map(\.slug.rawValue))))")
        }
        if !actions.isEmpty {
            lines.append("Actions: " + actions.joined(separator: " · "))
        }
        if !diff.edgesAdded.isEmpty || !diff.edgesRemoved.isEmpty {
            lines.append("Connections: \(diff.edgesAdded.count) added · \(diff.edgesRemoved.count) removed")
        }
        if !diff.headerChanges.isEmpty {
            lines.append("Details: " + diff.headerChanges.map { $0.replacingOccurrences(of: "_", with: " ") }
                .joined(separator: ", "))
        }
        return lines
    }

    /// Up to three names, then "+N".
    static func list(_ names: [String]) -> String {
        let shown = names.prefix(3).joined(separator: ", ")
        return names.count > 3 ? "\(shown), +\(names.count - 3)" : shown
    }

    /// "light · on_off, brightness" style capability line is drawn as chips; this is the row's secondary text.
    static func deviceTitle(_ row: ImportDeviceRow) -> String {
        row.hint.isEmpty ? row.ref.rawValue : row.hint
    }
}
