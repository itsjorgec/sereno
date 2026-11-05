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
    let capability: Capability
    let condition: DeviceEventConfig.Condition
    /// The comparison value (`nil` for `changed`), rendered once at registration: a trigger has no run
    /// context, so a `{{ … }}` value is rendered against an empty context.
    let target: JSONValue?
    let debounceMs: Int
    let onlyIfChanged: Bool

    /// Decodes and validates `config`, collecting every problem as a `ConfigIssue` (the `DeviceEventConfig`
    /// issues, then a malformed device id, an unknown capability, a capability the device lacks, and a value
    /// that cannot be rendered). `device_id: "any"` skips the device checks: devices paired later count too.
    static func parse(
        flowID: FlowID,
        slug: Slug,
        config: [String: JSONValue],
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
        let capability = Capability(string: decoded.capability)
        if capability == nil {
            issues.append(ConfigIssue(field: "capability", message: "is not a known capability."))
        }
        if let deviceID, let capability, let device = lookup(deviceID), !device.capabilities.contains(capability) {
            issues.append(ConfigIssue(field: "capability", message: "is not a capability of this device."))
        }
        var target: JSONValue?
        do {
            target = try decoded.value.map { value throws(TemplateError) in
                try Template.renderValue(value, context: [:])
            }
        } catch {
            issues.append(ConfigIssue(field: "value", message: "cannot be rendered: a trigger has no run context."))
        }
        guard issues.isEmpty, let capability, isAny || deviceID != nil else {
            throw DeviceTriggerError(issues: issues)
        }
        return DeviceTriggerRegistration(
            flowID: flowID,
            slug: slug,
            deviceID: deviceID,
            capability: capability,
            condition: decoded.condition,
            target: target,
            debounceMs: decoded.debounceMs,
            onlyIfChanged: decoded.onlyIfChanged
        )
    }

    /// Whether a change of `capability` on `device` concerns this trigger (any device when `deviceID` is `nil`).
    func watches(_ device: DeviceID, _ capability: Capability) -> Bool {
        capability == self.capability && (deviceID == nil || deviceID == device)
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
