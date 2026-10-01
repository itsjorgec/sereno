// DeviceVerification — the "Verifying…" state machine behind a manual write (PRD §7.2 A2, DESIGN §10): after
// `DeviceHub.write` the control shows Verifying… until a `DeviceEvent` for that device and capability carries the
// written value, or a `read` one second later confirms (or refutes) it. Pure; the model drives it.

import DeviceKit
import FlowEngine

public struct VerifyKey: Hashable, Sendable {
    public var device: DeviceID
    public var capability: Capability

    public init(_ device: DeviceID, _ capability: Capability) {
        self.device = device
        self.capability = capability
    }
}

public enum VerifyState: Sendable, Hashable {
    case idle
    case writing
    case verifying(expected: JSONValue)
    /// Confirmed; `value` is the notification's or the read-back value.
    case verified(value: JSONValue)
    /// The read-back differs from what was written (or failed): `readBack` is `nil` when the read failed.
    case notVerified(readBack: JSONValue?)
    case failed(String)

    public var isBusy: Bool {
        switch self {
        case .writing, .verifying: true
        default: false
        }
    }

    /// The status text next to the control.
    public var text: String? {
        switch self {
        case .idle: nil
        case .writing: "Writing…"
        case .verifying: "Verifying…"
        case .verified: "Verified"
        case .notVerified: "Not verified"
        case let .failed(message): message
        }
    }
}

public enum VerifyTracker {
    /// Whether `actual` counts as `expected` read back from the device: numbers within 1 (HomeKit rounds
    /// percentages and converts mireds), objects member by member, everything else exactly.
    public static func matches(_ expected: JSONValue, _ actual: JSONValue) -> Bool {
        switch (expected, actual) {
        case let (.number(lhs), .number(rhs)):
            abs(lhs - rhs) <= 1
        case let (.object(lhs), .object(rhs)):
            lhs.allSatisfy { key, value in rhs[key].map { matches(value, $0) } ?? false }
        default:
            expected == actual
        }
    }

    /// A notification arrived while `state` was pending: confirms only when it carries the written value.
    public static func receive(_ value: JSONValue, in state: VerifyState) -> VerifyState {
        guard case let .verifying(expected) = state, matches(expected, value) else { return state }
        return .verified(value: value)
    }

    /// The one-second read-back finished (`nil` when it threw).
    public static func finish(_ state: VerifyState, readBack: JSONValue?) -> VerifyState {
        guard case let .verifying(expected) = state else { return state }
        guard let readBack else { return .notVerified(readBack: nil) }
        return matches(expected, readBack) ? .verified(value: readBack) : .notVerified(readBack: readBack)
    }
}
