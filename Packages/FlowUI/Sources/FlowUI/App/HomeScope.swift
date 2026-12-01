// HomeScope — the pure rules of the home picker (D-157) and of what the selected home scopes (D-158; ADR 0041 §2):
// the picker's order, when it shows, which home is selected, what a home shows, and the D-161 warning text.
// UIKit-free; tested by `swift test`.

import DeviceKit
import FlowEngine
import FlowServices
import Foundation

public enum HomeScope {
    /// The picker's order: the homes HomeKit reports, by name, then the missing ones (open question 5), by name.
    /// Ties (two homes may share a name) keep a stable order by id.
    public static func sorted(_ homes: [HomeStatus]) -> [HomeStatus] {
        homes.sorted { lhs, rhs in
            if lhs.isRemoved != rhs.isRemoved {
                return !lhs.isRemoved
            }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    /// D-157: the picker shows only with more than one home (a missing one counts, so its Flows stay reachable);
    /// with one home or none the sidebar looks as it did before homes.
    public static func showsPicker(_ homes: [HomeStatus]) -> Bool {
        homes.count > 1
    }

    /// The selected home: the window's own choice while that home is known, else the runtime's (`homes.selected`,
    /// else the primary home), else the first home HomeKit still reports.
    public static func selection(local: HomeID?, homes: [HomeStatus]) -> HomeID? {
        if let local, homes.contains(where: { $0.id == local }) {
            return local
        }
        if let selected = homes.first(where: \.isSelected) {
            return selected.id
        }
        return sorted(homes).first { !$0.isRemoved }?.id
    }

    /// Whether something owned by `home` shows under `scope`. No scope (one home or none) shows everything; a Flow or
    /// device without a home (not assigned yet, a backend without homes) shows under every home, so nothing is
    /// hidden while the assignment pass has not run.
    public static func contains(_ home: HomeID?, scope: HomeID?) -> Bool {
        guard let scope, let home else { return true }
        return home == scope
    }

    /// The home a new Flow goes to: the selected home while HomeKit reports it, else the primary one (a missing home
    /// takes no new Flows); `nil` lets the runtime choose (no home known).
    public static func homeForNewFlow(selected: HomeID?, homes: [HomeStatus]) -> HomeID? {
        if let selected, let home = homes.first(where: { $0.id == selected }), !home.isRemoved {
            return selected
        }
        let live = sorted(homes).filter { !$0.isRemoved }
        return (live.first(where: \.isPrimary) ?? live.first)?.id
    }

    /// The home ⌃⌘<digit> selects (D-157): the first nine homes in picker order, `digit` 1…9.
    public static func home(forDigit digit: Int, in homes: [HomeStatus]) -> HomeID? {
        let ordered = sorted(homes)
        guard (1 ... 9).contains(digit), ordered.indices.contains(digit - 1) else { return nil }
        return ordered[digit - 1].id
    }

    /// D-161: the canvas and inspector text for `device_in_other_home`, naming both homes: "This device is in
    /// Beach House, not in this Flow's home. It still works; pick a device in Home A to fix it." Falls back to the
    /// engine's message when either name is unknown.
    public static func otherHomeMessage(deviceHome: String?, flowHome: String?) -> String? {
        guard let deviceHome, let flowHome else { return nil }
        return "This device is in \(deviceHome), not in this Flow's home. It still works; pick a device in "
            + "\(flowHome) to fix it."
    }

    /// The issues `flow` shows, with each `device_in_other_home` reworded to D-161 (the device's home and the
    /// Flow's home by name). `deviceHomes` maps a device id to its home's name.
    public static func reworded(
        _ issues: [FlowIssue], flow: Flow, deviceHomes: [String: String], flowHome: String?
    ) -> [FlowIssue] {
        guard issues.contains(where: { $0.code == .deviceInOtherHome }) else { return issues }
        return issues.map { issue in
            guard issue.code == .deviceInOtherHome, let slug = issue.action else { return issue }
            let foreign = flow.deviceUses.first { use in
                use.action == slug && use.field == (issue.field ?? use.field)
                    && deviceHomes[use.deviceID] != nil && deviceHomes[use.deviceID] != flowHome
            }
            guard let message = otherHomeMessage(
                deviceHome: foreign.flatMap { deviceHomes[$0.deviceID] }, flowHome: flowHome
            ) else { return issue }
            var reworded = issue
            reworded.message = message
            return reworded
        }
    }
}
