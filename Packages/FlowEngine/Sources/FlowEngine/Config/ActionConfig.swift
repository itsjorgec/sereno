// ActionConfig — the contract every typed per-action config implements (PRD §7; ADR 0023 §5; DESIGN §8).
//
// Task 3.1 adds one conforming type per `ActionType` under `Config/`; `Flow.validate()` reports their issues
// as `invalid_config`, and executors decode their config through them instead of reading raw keys.

/// One problem with an action's config, found at edit or import time (PRD §8 "validated at edit time",
/// DESIGN §8 validation banner).
public struct ConfigIssue: Sendable, Hashable {
    /// The config field path, in the same notation as `FlowIssue.field` (`rules[0].operator`, `headers["X"]`).
    public var field: String
    /// Human-readable; names the field and what was expected, never a context value.
    public var message: String

    public init(field: String, message: String) {
        self.field = field
        self.message = message
    }
}

/// A typed view over an action's `[String: JSONValue]` config (PRD §7). Conformers decode the raw
/// dictionary once, validate it, and expose typed fields to executors and to the inspector.
public protocol ActionConfig: Sendable, Hashable {
    /// The type this config belongs to.
    static var actionType: ActionType { get }
    /// Every problem in `config`, in field order; empty means `init(config:)` succeeds.
    static func issues(in config: [String: JSONValue]) -> [ConfigIssue]
    /// Decodes a config; returns `nil` when `issues(in:)` is not empty.
    init?(config: [String: JSONValue])
    /// The shape of the event this action emits (PRD §7 "Emits"), used by the autocomplete as the
    /// "declared shape" before any run exists (DESIGN §8). A `.string("any")` leaf admits any sub-path.
    static var declaredOutputShape: JSONValue { get }
    /// The shape of the event this action emits with `config`, for a type whose output depends on its config
    /// (Device Action `mode`, ADR 0033 §3). Must accept any config, also one with issues. Defaults to
    /// ``declaredOutputShape``.
    static func declaredOutputShape(for config: [String: JSONValue]) -> JSONValue
}

public extension ActionConfig {
    static func declaredOutputShape(for _: [String: JSONValue]) -> JSONValue {
        declaredOutputShape
    }
}
