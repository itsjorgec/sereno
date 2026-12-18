// SensitiveWrites — which Device Actions in a Flow arm a write to a lock, a security system or a garage door (ADR 0038
// §2 rule 1, the sereno-flows skill's list, ADR 0036 §6), and the product words the Touch ID prompt names them with
// (ADR 0038 §4). Pure: the Flow and a device lookup in, values out; `AppModel+SensitiveActions` is the only caller.

import DeviceKit
import FlowEngine
import Foundation

/// One sensitive write: an action, the capability it sets and one of its targets.
struct SensitiveWrite: Sendable, Hashable {
    enum Target: Sendable, Hashable {
        /// A device id as the config names it (`device_id`, or one entry of `device_ids[]`).
        case device(String)
        /// `device_id: "any"`: every device that reports the capability.
        case anyDevice
    }

    var actionID: ActionID
    /// The capability slug: `lock`, `security_system` or `target_position`.
    var capability: String
    var target: Target
    /// The target device's type, kept for the reason text of a custom-characteristic write (ADR 0038 note, 2026-11-16).
    var deviceType: DeviceType?

    init(actionID: ActionID, capability: String, target: Target, deviceType: DeviceType? = nil) {
        self.actionID = actionID
        self.capability = capability
        self.target = target
        self.deviceType = deviceType
    }
}

enum SensitiveWrites {
    static let lock = Capability.lock.stringValue
    static let securitySystem = Capability.securitySystem.stringValue
    static let targetPosition = Capability.targetPosition.stringValue

    /// Every sensitive write in `flow`, in action order then target order, without repeats. A Device Action counts
    /// when its mode is not `get` (absent means `set`) and its capability is `lock` or `security_system`, or is
    /// `target_position` and the target is a `garage_door` (or "any device"). The node's own enabled flag does not
    /// matter. The config is read leniently, so a Flow being edited (even an invalid one) is still checked.
    static func find(in flow: Flow, deviceType: (String) -> DeviceType?) -> [SensitiveWrite] {
        var found: [SensitiveWrite] = []
        var seen: Set<SensitiveWrite> = []
        for action in flow.actions where action.type == .deviceAction {
            let config = action.config
            guard config["mode"]?.stringValue != DeviceActionConfig.Mode.get.rawValue,
                  let capability = config["capability"]?.stringValue
            else { continue }
            for target in targets(config) where counts(capability, target, deviceType) {
                var type: DeviceType?
                if case let .device(id) = target {
                    type = deviceType(id)
                }
                let write = SensitiveWrite(
                    actionID: action.id,
                    capability: capability,
                    target: target,
                    deviceType: type
                )
                if seen.insert(write).inserted {
                    found.append(write)
                }
            }
        }
        return found
    }

    /// The writes in `next` that `previous` did not have (a save of an enabled Flow prompts only for these).
    static func gained(in next: [SensitiveWrite], over previous: [SensitiveWrite]) -> [SensitiveWrite] {
        let before = Set(previous)
        return next.filter { !before.contains($0) }
    }

    private static func targets(_ config: [String: JSONValue]) -> [SensitiveWrite.Target] {
        var result: [SensitiveWrite.Target] = []
        if let single = config["device_id"]?.stringValue {
            result.append(single == DeviceActionConfig.anyDevice ? .anyDevice : .device(single))
        }
        for entry in config["device_ids"]?.arrayValue ?? [] {
            if let id = entry.stringValue {
                result.append(id == DeviceActionConfig.anyDevice ? .anyDevice : .device(id))
            }
        }
        return result
    }

    private static func counts(
        _ capability: String, _ target: SensitiveWrite.Target, _ deviceType: (String) -> DeviceType?
    ) -> Bool {
        switch capability {
        case lock, securitySystem:
            return true
        case targetPosition:
            guard case let .device(id) = target else { return true }
            return deviceType(id) == .garageDoor
        default:
            guard case .custom = Capability(string: capability) else { return false }
            guard case let .device(id) = target else { return true }
            return deviceType(id).map(customGuarded.contains) ?? false
        }
    }

    /// Device types whose custom (vendor) characteristics count as sensitive writes (ADR 0038 note, 2026-11-16).
    private static let customKinds: [DeviceType: String] = [
        .lock: "lock", .securitySystem: "security system", .garageDoor: "garage door",
    ]
    private static var customGuarded: Set<DeviceType> {
        Set(customKinds.keys)
    }

    private static func isCustom(_ capability: String) -> Bool {
        if case .custom = Capability(string: capability) {
            return true
        }
        return false
    }

    // MARK: - Product words (ADR 0038 §4)

    /// "the Front Door lock", "the Front Door lock and 2 more", "the Garage Door", "the Alarm security system";
    /// never an id or a slug. A device the Home does not know reads "a lock" (or "a garage door", ...); "any device"
    /// reads "every garage door". `nil` when `writes` is empty.
    static func devicePhrase(_ writes: [SensitiveWrite], deviceName: (String) -> String?) -> String? {
        var targets: [SensitiveWrite] = []
        for write in writes
            where !targets.contains(where: { $0.capability == write.capability && $0.target == write.target })
        {
            targets.append(write)
        }
        guard let first = targets.first else { return nil }
        let phrase = phrase(first.capability, first.target, first.deviceType, deviceName)
        return targets.count > 1 ? "\(phrase) and \(targets.count - 1) more" : phrase
    }

    private static func phrase(
        _ capability: String, _ target: SensitiveWrite.Target, _ type: DeviceType?, _ deviceName: (String) -> String?
    ) -> String {
        if isCustom(capability) {
            return customPhrase(target, type, deviceName)
        }
        let noun = switch capability {
        case lock: "lock"
        case securitySystem: "security system"
        default: "garage door"
        }
        guard case let .device(id) = target else {
            return capability == targetPosition ? "every garage door" : "every \(noun)"
        }
        guard let name = deviceName(id)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "a \(noun)"
        }
        // A garage door is named by itself; a name that already ends in its noun ("Front Door Lock") is not repeated.
        if capability == targetPosition || name.lowercased().hasSuffix(noun) {
            return "the \(name)"
        }
        return "the \(name) \(noun)"
    }

    /// "enable “Night lock”, which controls the Front Door lock".
    /// "a custom characteristic on Front Door (lock)"; "on any device" for the "any" target.
    private static func customPhrase(
        _ target: SensitiveWrite.Target, _ type: DeviceType?, _ deviceName: (String) -> String?
    ) -> String {
        guard case let .device(id) = target else { return "a custom characteristic on any device" }
        let kind = type.flatMap { customKinds[$0] }.map { " (\($0))" } ?? ""
        let name = deviceName(id)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "a custom characteristic on a device\(kind)" : "a custom characteristic on \(name)\(kind)"
    }

    static func enableReason(flowName: String, devices: String) -> String {
        "enable “\(flowName)”, which controls \(devices)"
    }

    /// "save “Night lock” while it is enabled; it now controls the Front Door lock".
    static func saveReason(flowName: String, devices: String) -> String {
        "save “\(flowName)” while it is enabled; it now controls \(devices)"
    }
}

/// The fixed reasons of the other gestures (ADR 0038 §4), shown after "Sereno is trying to".
enum SensitiveReason {
    static let webhookLAN = "accept webhooks from other devices on your network"
    static let exportEverything = "export everything Sereno stores to a file"
    static let exportDiagnostics = "export diagnostics to a file"
    static let turnOff = "stop asking for Touch ID before sensitive actions"
    // Settings › MCP (ADR 0038 note 2026-11-17, ADR 0039 §3, D-139; client-generic words, owner 2026-11-17).
    static let mcpEnable = "allow MCP clients on this Mac"
    static let mcpReveal = "show the MCP token"
    static let mcpCopy = "copy the MCP token into a connect line"
    static let mcpRotate = "rotate the MCP token"

    /// A generated webhook secret (ADR 0047): asked on every press, whatever the setting says.
    static func copyWebhookSecret(path: String) -> String {
        "copy the webhook secret for /hooks/\(path)"
    }

    static func rotateWebhookSecret(path: String) -> String {
        "rotate the webhook secret for /hooks/\(path)"
    }

    static func deleteCredential(_ name: String) -> String {
        "delete the credential “\(name)”"
    }
}
