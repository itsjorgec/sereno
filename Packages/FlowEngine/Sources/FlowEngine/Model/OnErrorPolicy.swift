// OnErrorPolicy — what an action does when it errors (PRD §7, D-11).
//
// The policy is not a stored property of `Action`: it is read from the action's `config`, where the
// inspector footer writes the `on_error` and `retry` keys exactly as the mockup fixture stores them
// (`mockups/shared/sample-flow.js`, D-11).

/// The common `on_error` behaviour of an action: `stop` | `continue` | `retry {count, backoff}`
/// (PRD §7, D-11).
public enum OnErrorPolicy: Sendable, Hashable {
    /// Abort the Run at this action (the default when `on_error` is absent or unrecognised).
    case stop
    /// Emit the error event and carry on down the `default` port.
    case `continue`
    /// Re-attempt the action `count` more times with the given backoff.
    case retry(count: Int, backoff: Backoff)

    /// How the delay between retries grows (PRD §7.2 A1 `retry {count, backoff}`).
    public enum Backoff: String, CaseIterable, Sendable, Codable {
        /// The same wait between every attempt.
        case fixed
        /// A doubling wait between attempts.
        case exponential
    }

    /// The policy used when `config` carries no usable `on_error` key (PRD §7 states no default;
    /// `stop` is the conservative reading and matches the inspector's `on_error` default in
    /// `mockups/shared/sample-flow.js` `COMMON_FIELDS`).
    public static let `default` = OnErrorPolicy.stop

    /// The retry count used when `on_error` is `retry` but `retry.count` is missing (PRD §7 states
    /// no default).
    public static let defaultRetryCount = 3

    /// The backoff used when `on_error` is `retry` but `retry.backoff` is missing (PRD §7 states no
    /// default).
    public static let defaultRetryBackoff = Backoff.exponential

    /// Reads the policy out of an action's `config` using the `on_error` and `retry` keys
    /// (PRD §7, D-11). Anything unrecognised reads as `.stop`.
    public init(config: [String: JSONValue]) {
        switch config["on_error"]?.stringValue {
        case "continue":
            self = .continue
        case "retry":
            let retry = config["retry"]
            let count = retry?["count"]?.intValue ?? OnErrorPolicy.defaultRetryCount
            let backoff = (retry?["backoff"]?.stringValue).flatMap(Backoff.init(rawValue:))
            self = .retry(count: count, backoff: backoff ?? OnErrorPolicy.defaultRetryBackoff)
        default:
            self = OnErrorPolicy.default
        }
    }

    /// The value written to the `on_error` config key for this policy (PRD §7, D-11).
    public var configKeyword: String {
        switch self {
        case .stop: "stop"
        case .continue: "continue"
        case .retry: "retry"
        }
    }
}
