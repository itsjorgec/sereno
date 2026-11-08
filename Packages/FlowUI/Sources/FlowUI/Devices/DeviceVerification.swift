// DeviceVerification — the "Verifying…" state machine behind a manual write (PRD §7.2 A2, DESIGN §10): after
// `DeviceHub.write` the control shows Verifying… until a `DeviceEvent` for that device and capability carries the
// written value (what `DeviceHub.write` returned: snapped to the device's step, ADR 0034 §6), or a `read` one second
// later confirms it, finds the device rounded it (D-114), or refutes it. Pure; the model drives it.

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
    /// The read-back is a number other than the number written (by more than ``VerifyTracker/matches(_:_:)``'s
    /// tolerance) and other than the value before the write (the value moved): the device rounded it on its own, a
    /// fan that reports no step but takes only 25 / 50 / 75 / 100. Not an error (D-114): the control moves to `value`.
    case rounded(to: JSONValue)
    /// The read-back failed (`readBack` is `nil`), is still the value before the write (the device ignored it), or
    /// differs from what was written and is not a number.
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
        case .rounded: "Rounded by the device"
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

    /// The one-second read-back finished (`nil` when it threw). `previous` is the value the device reported before
    /// the write (`nil` when none was known). A number that differs from the number written is `.rounded` (D-114)
    /// only when the value moved: a read-back that still matches `previous` means the device ignored the write, which
    /// is `.notVerified`, as is any other mismatch. With no `previous` a differing number is `.rounded`.
    public static func finish(_ state: VerifyState, readBack: JSONValue?, previous: JSONValue? = nil) -> VerifyState {
        guard case let .verifying(expected) = state else { return state }
        guard let readBack else { return .notVerified(readBack: nil) }
        if matches(expected, readBack) {
            return .verified(value: readBack)
        }
        if case .number = expected, case .number = readBack, !(previous.map { matches($0, readBack) } ?? false) {
            return .rounded(to: readBack)
        }
        return .notVerified(readBack: readBack)
    }
}
