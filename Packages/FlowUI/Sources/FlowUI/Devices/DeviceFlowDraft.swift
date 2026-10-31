// DeviceFlowDraft — "Create Flow from this device" (DESIGN §10): the capability, condition and optional value
// the sheet collects, turned into a Device Event trigger action whose config `DeviceEventConfig` accepts.

import DeviceKit
import FlowEngine
import Foundation

public struct DeviceFlowDraft: Sendable, Hashable {
    public var device: Device
    public var capability: Capability
    public var condition: DeviceEventConfig.Condition
    /// The text of the value field: a number, a word, or "low, high" for `between`.
    public var valueText: String

    public init(
        device: Device,
        capability: Capability? = nil,
        condition: DeviceEventConfig.Condition = .changed,
        valueText: String = ""
    ) {
        self.device = device
        self.capability = capability ?? Self.capabilities(of: device).first ?? .onOff
        self.condition = condition
        self.valueText = valueText
    }

    /// The capabilities a trigger can watch: the device's, in its order.
    public static func capabilities(of device: Device) -> [Capability] {
        device.capabilities
    }

    /// The conditions that make sense for `capability`: numbers get all seven, everything else `changed` and
    /// `equals`.
    public static func conditions(for capability: Capability) -> [DeviceEventConfig.Condition] {
        if case .number = capability.valueKind {
            return DeviceEventConfig.Condition.allCases
        }
        return [.changed, .equals]
    }

    public static func label(of condition: DeviceEventConfig.Condition) -> String {
        switch condition {
        case .changed: "changes"
        case .equals: "equals"
        case .greaterThan: "is greater than"
        case .lessThan: "is less than"
        case .between: "is between"
        case .crossesAbove: "crosses above"
        case .crossesBelow: "crosses below"
        }
    }

    public var needsValue: Bool {
        condition != .changed
    }

    /// The value field's parsed value; `nil` when it is required and not valid (or not needed).
    public var value: JSONValue? {
        guard needsValue else { return nil }
        return Self.parse(valueText, condition: condition, capability: capability)
    }

    public var isValid: Bool {
        !needsValue || value != nil
    }

    /// The trigger action's config (`device_id`, `capability`, `condition`, `value`).
    public var config: [String: JSONValue] {
        var config: [String: JSONValue] = [
            "device_id": .string(device.id.rawValue),
            "capability": .string(capability.stringValue),
            "condition": .string(condition.rawValue),
        ]
        if let value {
            config["value"] = value
        }
        return config
    }

    public var flowName: String {
        let tail = needsValue
            ? "\(Self.label(of: condition)) \(valueText.trimmingCharacters(in: .whitespaces))"
            : Self.label(of: condition)
        return "\(device.name) \(DeviceLabels.name(of: capability, on: device).lowercased()) \(tail)"
    }

    /// The Device Event trigger.
    public func action(slug: Slug = "device_event") -> Action {
        Action(
            slug: slug,
            type: .deviceEvent,
            name: "\(device.name) · \(DeviceLabels.name(of: capability, on: device))",
            config: config
        )
    }

    /// `flow` with the trigger as its only action (the Flow stays as `createFlow` made it: disabled).
    /// Notify title; the payload keys land with task 7b.1 (D-44), templates are plain strings.
    public static let notifyTitle = "{{ trigger.device.name }} is now {{ trigger.value_text }}"
    public static let notifyBody =
        "Was {{ trigger.previous_value_text }} \u{00B7} {{ trigger.changed_at | format_date }}"

    /// The Notify action wired after the trigger.
    public func notifyAction(slug: Slug = "notify") -> Action {
        Action(
            slug: slug,
            type: .notify,
            name: "Notify",
            config: ["channel": "macos", "title": .string(Self.notifyTitle), "body": .string(Self.notifyBody)],
            position: Point(x: 320, y: 0)
        )
    }

    public func applying(to flow: Flow) -> Flow {
        var flow = flow
        let trigger = action()
        let notify = notifyAction()
        flow.actions = [trigger, notify]
        flow.edges = [Edge(from: trigger.slug, to: notify.slug)]
        return flow
    }

    /// "on" / "off" / "true" / "false" for booleans, one of the values for enumerations, numbers, and
    /// "low, high" pairs for `between`.
    public static func parse(
        _ text: String,
        condition: DeviceEventConfig.Condition,
        capability: Capability
    ) -> JSONValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch condition {
        case .changed:
            return nil
        case .greaterThan, .lessThan, .crossesAbove, .crossesBelow:
            return Double(trimmed).map(JSONValue.number)
        case .between:
            let parts = trimmed.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2, let low = parts[0], let high = parts[1], low <= high else { return nil }
            return .array([.number(low), .number(high)])
        case .equals:
            return parseEquals(trimmed, capability)
        }
    }

    private static func parseEquals(_ text: String, _ capability: Capability) -> JSONValue? {
        switch capability.valueKind {
        case .boolean:
            switch text.lowercased() {
            case "true", "on", "yes": .bool(true)
            case "false", "off", "no": .bool(false)
            default: nil
            }
        case let .enumeration(values):
            values.contains(text) ? .string(text) : nil
        case .number:
            Double(text).map(JSONValue.number)
        case .object, .event, .any:
            Double(text).map(JSONValue.number) ?? .string(text)
        }
    }
}
