// ImportText — the import sheet's strings that depend on data (counts, the diff summary), kept pure for tests.

import FlowEngine
import FlowFormat

enum ImportText {
    static let disabledNote = "Imported Flows start disabled."
    /// The subtitle when the document came from a Docs example (D-178).
    static let docsNote = "From Sereno Docs. It starts disabled."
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

    static func duplicatedMessage(name: String, home: String) -> String {
        "Duplicated '\(name)' to \(home) (disabled)"
    }

    /// The duplicate sheet's title (D-159).
    static func duplicateTitle(home: String) -> String {
        "Duplicate to \(home)"
    }

    static let duplicateNote = "The copy starts disabled. Devices are picked among this home's."

    /// A mapping row's prompt in a duplicate: "pick a light in Beach House".
    static func duplicatePrompt(_ row: ImportDeviceRow, home: String) -> String {
        "pick a \(FlowFormat.displayFragment(row.type)) in \(home)"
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

    // MARK: Dashboards (D-127)

    static let dashboardNote = "Imported dashboards keep their time range. Panel queries run only after the import."

    /// "3 panels · reads builtin_flow_runs, user_humidity"; "No panels" for an empty dashboard.
    static func dashboardSummary(_ plan: DashboardImportPlan) -> String {
        let panels = switch plan.panelCount {
        case 0: "No panels"
        case 1: "1 panel"
        default: "\(plan.panelCount) panels"
        }
        guard !plan.tables.isEmpty else { return panels }
        return "\(panels) · reads \(plan.tables.joined(separator: ", "))"
    }

    static func missingTable(_ name: String) -> String {
        "There is no table “\(name)” here; the panels that read it show an error until it exists."
    }

    static func dashboardConflictTitle(slug: Slug) -> String {
        "A dashboard with slug `\(slug.rawValue)` exists"
    }

    static func importedDashboardMessage(name: String) -> String {
        "Imported dashboard '\(name)'"
    }

    /// What importing `incoming` over `existing` changes, one short line each; one "no changes" line when the name,
    /// description, time range and panels (frames, SQL, options) are all the same.
    static func changes(from existing: Dashboard, to incoming: Dashboard) -> [String] {
        var lines: [String] = []
        if existing.name != incoming.name {
            lines.append("Name: \(existing.name) → \(incoming.name)")
        }
        if (existing.description ?? "") != (incoming.description ?? "") {
            lines.append("Description changes")
        }
        if existing.panels.count != incoming.panels.count {
            lines.append("Panels: \(existing.panels.count) → \(incoming.panels.count)")
        } else if !samePanels(existing.panels, incoming.panels) {
            lines.append("Panels: \(incoming.panels.count), some changed")
        }
        if DashboardTimeRange.resolved(existing.timeRange) != DashboardTimeRange.resolved(incoming.timeRange) {
            lines.append("Time range changes")
        }
        return lines.isEmpty ? ["No changes to the name, panels or time range."] : lines
    }

    /// Panels equal in order, ignoring their ids (an export of a copy has other ids).
    private static func samePanels(_ lhs: [Panel], _ rhs: [Panel]) -> Bool {
        zip(lhs, rhs).allSatisfy { left, right in
            left.title == right.title && left.frame == right.frame && left.sql == right.sql
                && left.options == right.options && left.refreshSeconds == right.refreshSeconds
        }
    }

    /// "light · on_off, brightness" style capability line is drawn as chips; this is the row's secondary text.
    static func deviceTitle(_ row: ImportDeviceRow) -> String {
        FlowFormat.displayFragment(row.hint.isEmpty ? row.ref.rawValue : row.hint)
    }

    /// The device ref's declared type, a fragment at most (the document's text is unbounded).
    static func deviceType(_ row: ImportDeviceRow) -> String {
        FlowFormat.displayFragment(row.type)
    }

    /// The most capability chips one device row draws before a "+N" chip.
    static let maxCapabilityChips = 8

    /// The row's capability chips: distinct capabilities, each a fragment at most, at most ``maxCapabilityChips``,
    /// then "+N" for the rest.
    static func capabilityChips(_ capabilities: [String]) -> [String] {
        var seen: Set<String> = []
        let distinct = capabilities.filter { seen.insert($0).inserted }
        var chips = distinct.prefix(maxCapabilityChips).map { FlowFormat.displayFragment($0) }
        if distinct.count > maxCapabilityChips {
            chips.append("+\(distinct.count - maxCapabilityChips)")
        }
        return chips
    }

    static let summaryTitle = "What it does"
}
