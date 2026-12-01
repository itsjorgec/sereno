// HomeAssignment — which home each Flow without one belongs to (ADR 0041 §10): a pure function over Flows, device
// homes and homes. `AppRuntime+Homes.swift` runs it once HomeKit reports homes and writes the result.

import DeviceKit
import FlowEngine
import Foundation

/// The result of the home assignment pass (ADR 0041 §10). Ids only: the summary that reaches the log is
/// ``logLine``, counts only (§11).
public struct HomeAssignment: Sendable, Hashable {
    /// The home each Flow without one gets.
    public var assignments: [FlowID: HomeID] = [:]
    /// Flows whose concrete devices are in several homes (rule 3): their foreign steps get `device_in_other_home`.
    public var mixed: Set<FlowID> = []
    /// Flows with an `"any"` device step assigned while more than one home exists: `"any"` now means their home only.
    public var narrowed: Set<FlowID> = []
    /// Flows that call a Flow (Send to Flow) found in another home but not in their own (rule 5).
    public var crossHomeCalls: Set<FlowID> = []
    /// Flows the store did not assign because their slug is taken in the planned home (`FlowRepository.assignHomes`
    /// skips them); they stay without a home until renamed. Filled by the runner, never by
    /// ``plan(flows:deviceHomes:homes:)``.
    public var slugClashes: Set<FlowID> = []

    public init(
        assignments: [FlowID: HomeID] = [:],
        mixed: Set<FlowID> = [],
        narrowed: Set<FlowID> = [],
        crossHomeCalls: Set<FlowID> = []
    ) {
        self.assignments = assignments
        self.mixed = mixed
        self.narrowed = narrowed
        self.crossHomeCalls = crossHomeCalls
    }

    /// The app log's summary: counts only, never a name or an id (ADR 0041 §10, §11).
    public var logLine: String {
        "homes assigned flows=\(assignments.count) mixed=\(mixed.count) narrowed=\(narrowed.count) "
            + "cross_home_calls=\(crossHomeCalls.count) slug_clashes=\(slugClashes.count)"
    }

    /// Whether the one-time notice has anything to name (D-161).
    public var needsNotice: Bool {
        !(mixed.isEmpty && narrowed.isEmpty && crossHomeCalls.isEmpty && slugClashes.isEmpty)
    }

    /// The pass (ADR 0041 §10), for every Flow in `flows` whose `homeID` is `nil`; Flows that have a home are only
    /// read (as Send to Flow callers and targets). Nothing is assigned when `homes` is empty.
    ///
    /// 1. A Flow's concrete device ids (``Flow/deviceUses``, each id once) are counted by their home in
    ///    `deviceHomes`; ids not in it are ignored.
    /// 2. All in one home: that home.
    /// 3. Several homes: the home with the most, a tie going to the primary home (``HomeInfo/primary(of:)``), then to
    ///    the first by name (``HomeInfo/sorted(_:)``); the Flow is ``mixed``.
    /// 4. No concrete device: when every Flow that calls it through Send to Flow is in one and the same home (already,
    ///    or by this pass), that home; otherwise (no caller, or callers in several homes) the primary home.
    /// 5. A Flow that calls a slug which exists only in other homes than its own after the pass is a
    ///    ``crossHomeCalls`` entry.
    public static func plan(flows: [Flow], deviceHomes: [String: HomeID], homes: [HomeInfo]) -> HomeAssignment {
        guard let primary = HomeInfo.primary(of: homes)?.id else { return HomeAssignment() }
        let order = HomeInfo.sorted(homes).map(\.id)
        var result = HomeAssignment()
        var deviceless: [Flow] = []
        for flow in flows where flow.homeID == nil {
            var counts: [HomeID: Int] = [:]
            for id in Set(flow.deviceUses.map(\.deviceID)) {
                if let home = deviceHomes[id] {
                    counts[home, default: 0] += 1
                }
            }
            guard let most = counts.values.max() else {
                deviceless.append(flow)
                continue
            }
            let leaders = Set(counts.filter { $0.value == most }.keys)
            result.assignments[flow.id] = leaders.contains(primary) ? primary
                : order.first(where: leaders.contains) ?? leaders.min() ?? primary
            if counts.count > 1 {
                result.mixed.insert(flow.id)
            }
        }
        result.assignDeviceless(deviceless, among: flows, primary: primary)
        let home = { (flow: Flow) in flow.homeID ?? result.assignments[flow.id] }
        for flow in flows where result.assignments[flow.id] != nil {
            if homes.count > 1, flow.usesAnyDevice {
                result.narrowed.insert(flow.id)
            }
            let own = home(flow)
            let crosses = flow.sendToFlowTargets.contains { target in
                let found = flows.filter { $0.slug == target && $0.id != flow.id }
                return !found.isEmpty && !found.contains { home($0) == own }
            }
            if crosses {
                result.crossHomeCalls.insert(flow.id)
            }
        }
        return result
    }

    /// Rule 4, repeated until nothing changes so a chain of device-less Flows follows its first caller with a home;
    /// what is left goes to `primary`.
    private mutating func assignDeviceless(_ pending: [Flow], among flows: [Flow], primary: HomeID) {
        var pending = pending
        var progressed = true
        while progressed, !pending.isEmpty {
            progressed = false
            for flow in pending {
                let callers = flows.filter { $0.id != flow.id && $0.sendToFlowTargets.contains(flow.slug) }
                guard !callers.isEmpty else { continue }
                let callerHomes = callers.map { $0.homeID ?? assignments[$0.id] }
                guard !callerHomes.contains(where: { $0 == nil }) else { continue }
                let distinct = Set(callerHomes.compactMap(\.self))
                assignments[flow.id] = distinct.count == 1 ? distinct.first : primary
                progressed = true
            }
            pending.removeAll { assignments[$0.id] != nil }
        }
        for flow in pending {
            assignments[flow.id] = primary
        }
    }
}

extension Flow {
    /// The literal `target_flow` slugs of the Flow's Send to Flow actions; a templated target names no Flow.
    var sendToFlowTargets: [Slug] {
        actions.compactMap { action in
            guard action.type == .sendToFlow, let text = action.config["target_flow"]?.stringValue,
                  !Template.containsExpression(text)
            else { return nil }
            return Slug(rawValue: text)
        }
    }

    /// Whether a Device Event or Device Action names `"any"` (ADR 0032 §2, ADR 0033 §1).
    var usesAnyDevice: Bool {
        actions.contains { action in
            (action.type == .deviceEvent || action.type == .deviceAction)
                && action.config["device_id"]?.stringValue == DeviceEventConfig.anyDevice
        }
    }
}
