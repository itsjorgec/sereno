// DeviceTriggerRegistration — one validated Device Event trigger and its condition rule (PRD §7.1 T1,
// ADR 0025 §3).

import FlowEngine
import Foundation

/// A registered Device Event trigger: the decoded `DeviceEventConfig` with its device id and capability
/// parsed, and its comparison value rendered.
struct DeviceTriggerRegistration: Sendable {
    let flowID: FlowID
    let slug: Slug
    /// The watched device, or `nil` for `device_id: "any"`: every device reporting `capability` (ADR 0032 §2).
    let deviceID: DeviceID?
    /// The Flow's home (ADR 0041 §4): an `"any"` trigger watches only that home's devices; `nil` (a Flow without a
    /// home) watches every device, as before homes. A named device is watched whatever its home.
    var homeID: HomeID?
    /// The watched capability. A legacy `custom(<UUID>)` that moved in ADR 0034 is already resolved here when the
    /// device is known (or the characteristic moved on every type); see ``legacyAlias`` for the rest.
    let capability: Capability
    /// For a legacy `custom(<UUID>)` that could not be resolved at registration (the device is not known yet and
    /// the characteristic moved only on some types): the capability it became, also watched (ADR 0034 §7).
    let legacyAlias: Capability?
    let condition: DeviceEventConfig.Condition
    /// The comparison value (`nil` for `changed`), rendered once at registration: a trigger has no run
    /// context, so a `{{ … }}` value is rendered against an empty context.
    let target: JSONValue?
    let debounceMs: Int
    let onlyIfChanged: Bool
    /// `held_for` in seconds: the trigger fires once the condition has held this long (ADR 0025 §3, notes
    /// 2026-11-16); `nil` fires on the change itself.
    let heldForSeconds: Double?
    /// `ignore_flow_writes` (ADR 0040 §7): a change the hub attributes to a Flow's own write does not fire this.
    var ignoreFlowWrites = false

    /// Decodes and validates `config`, collecting every problem as a `ConfigIssue` (the `DeviceEventConfig`
    /// issues, then a malformed device id, an unknown capability, a capability the device lacks, and a value
    /// that cannot be rendered). `device_id: "any"` skips the device checks: devices paired later count too.
    static func parse(
        flowID: FlowID,
        slug: Slug,
        config: [String: JSONValue],
        homeID: HomeID? = nil,
        device lookup: (DeviceID) -> Device?
    ) throws(DeviceTriggerError) -> DeviceTriggerRegistration {
        guard let decoded = DeviceEventConfig(config: config) else {
            throw DeviceTriggerError(issues: DeviceEventConfig.issues(in: config))
        }
        var issues: [ConfigIssue] = []
        let isAny = decoded.matchesAnyDevice
        let deviceID = isAny ? nil : DeviceID(rawValue: decoded.deviceID)
        if deviceID == nil, !isAny {
            issues.append(ConfigIssue(field: "device_id", message: "is not a device id (backend:accessory:service)."))
        }
        var capability = Capability(string: decoded.capability)
        var legacyAlias: Capability?
        if capability == nil {
            issues.append(ConfigIssue(field: "capability", message: "is not a known capability."))
        }
        if let configured = capability {
            let device = deviceID.flatMap(lookup)
            (capability, legacyAlias) = resolve(configured, on: device, isAny: isAny)
            if device != nil, capability == nil {
                issues.append(ConfigIssue(field: "capability", message: "is not a capability of this device."))
            }
        }
        var target: JSONValue?
        do {
            target = try decoded.value.map { value throws(TemplateError) in
                try Template.renderValue(value, context: [:])
            }
        } catch {
            issues.append(ConfigIssue(field: "value", message: "cannot be rendered: a trigger has no run context."))
        }
        if decoded.heldFor != nil, capability?.valueKind == .event {
            issues.append(ConfigIssue(
                field: "held_for", message: "does not apply to a button: a press has no state to hold."
            ))
        }
        guard issues.isEmpty, let capability, isAny || deviceID != nil else {
            throw DeviceTriggerError(issues: issues)
        }
        return DeviceTriggerRegistration(
            flowID: flowID,
            slug: slug,
            deviceID: deviceID,
            homeID: homeID,
            capability: capability,
            legacyAlias: legacyAlias,
            condition: decoded.condition,
            target: target,
            debounceMs: decoded.debounceMs,
            onlyIfChanged: decoded.onlyIfChanged,
            heldForSeconds: decoded.heldFor?.seconds,
            ignoreFlowWrites: decoded.ignoreFlowWrites
        )
    }

    /// The run-time fallback of ADR 0034 §7 for a configured capability: on a known device, what the device
    /// reports (itself, or the standard capability a legacy `custom(<UUID>)` became on its type; `nil` when neither);
    /// on an unknown device or `"any"`, a legacy custom that moved on every type is replaced. One that moved only on
    /// some types is kept; for a named device not known yet its new capability is returned as the alias to watch as
    /// well (that device had the characteristic, so the new capability is that characteristic once it connects).
    /// `"any"` gets no alias: it would watch the new capability on every device, whatever its type.
    private static func resolve(_ configured: Capability, on device: Device?, isAny: Bool)
        -> (capability: Capability?, alias: Capability?)
    {
        if let device {
            return (device.resolvedCapability(configured), nil)
        }
        if let resolved = Capability.resolvingLegacy(configured, on: nil) {
            return (resolved, nil)
        }
        guard !isAny, case let .custom(id) = configured else { return (configured, nil) }
        return (configured, Capability.legacyCustom[id.uppercased()]?.capability)
    }

    /// Whether a change of `capability` on `device` concerns this trigger (any device when `deviceID` is `nil`).
    func watches(_ device: DeviceID, _ capability: Capability) -> Bool {
        (capability == self.capability || capability == legacyAlias) && (deviceID == nil || deviceID == device)
    }

    /// Whether a device in `home` (`nil`: unknown or none) is in this trigger's reach (ADR 0041 §4): always for a
    /// named device or a trigger without a home; for `"any"` with a home, only a device of that home.
    func reaches(deviceIn home: HomeID?) -> Bool {
        deviceID != nil || homeID == nil || homeID == home
    }

    /// `watches(_:_:)` for a device in `home`, also true when `capability` is a custom whose treated alias gives
    /// `device` the standard
    /// capability this trigger names (`treated`, from `Device.treatedCapability(for:)`; ADR 0037 §7). The alias is
    /// looked up when the change arrives, not at registration, so a later alias change needs no re-registration.
    func watches(_ device: DeviceID, in home: HomeID?, _ capability: Capability, treatedAs treated: Capability?)
        -> Bool
    {
        reaches(deviceIn: home) && (watches(device, capability) || treated.map { watches(device, $0) } == true)
    }

    /// Whether `value` satisfies the condition on its own, for a held trigger (`held_for`): only the state
    /// conditions are allowed there, and they ignore the previous value.
    func holds(_ value: JSONValue) -> Bool {
        DeviceTriggerCondition.holds(condition, target: target, previous: nil, value: value)
    }

    /// Whether a change from `previous` (`nil` when unknown) to `value` fires this trigger (ADR 0025 §3):
    /// `only_if_changed` drops a value equal to a known previous one, then the condition decides. An event-like
    /// capability (`button`) has no state to compare: every press counts, even one equal to the last, so its
    /// previous value is ignored here (`changed` holds, `only_if_changed` never drops it).
    func fires(previous: JSONValue?, value: JSONValue) -> Bool {
        let previous = capability.valueKind == .event ? nil : previous
        if onlyIfChanged, let previous, LooseValue.equal(previous, value) {
            return false
        }
        return DeviceTriggerCondition.holds(condition, target: target, previous: previous, value: value)
    }
}

/// The seven PRD §7.1 T1 conditions over `(previous, value)` (ADR 0025 §3). Ordering conditions compare
/// numerically (numbers and numeric strings, `LooseValue`); a non-numeric side never satisfies them.
enum DeviceTriggerCondition {
    static func holds(
        _ condition: DeviceEventConfig.Condition,
        target: JSONValue?,
        previous: JSONValue?,
        value: JSONValue
    ) -> Bool {
        let number = LooseValue.numeric(value)
        let bound = target.flatMap(LooseValue.numeric)
        switch condition {
        case .changed:
            return previous.map { !LooseValue.equal($0, value) } ?? true
        case .equals:
            return target.map { LooseValue.equal(value, $0) } ?? false
        case .greaterThan:
            return compare(number, bound, >)
        case .lessThan:
            return compare(number, bound, <)
        case .between:
            return isBetween(number, target)
        case .crossesAbove:
            // Unknown previous never crosses (ADR 0025 §3): at or below the bound, then above it.
            let before = previous.flatMap(LooseValue.numeric)
            return compare(before, bound, <=) && compare(number, bound, >)
        case .crossesBelow:
            let before = previous.flatMap(LooseValue.numeric)
            return compare(before, bound, >=) && compare(number, bound, <)
        }
    }

    private static func compare(_ lhs: Double?, _ rhs: Double?, _ op: (Double, Double) -> Bool) -> Bool {
        guard let lhs, let rhs else { return false }
        return op(lhs, rhs)
    }

    /// `between` is inclusive at both bounds (ADR 0025 §3); `target` is a `[low, high]` pair.
    private static func isBetween(_ number: Double?, _ target: JSONValue?) -> Bool {
        guard let number, let pair = target?.arrayValue, pair.count == 2,
              let low = LooseValue.numeric(pair[0]), let high = LooseValue.numeric(pair[1])
        else { return false }
        return low <= number && number <= high
    }
}
