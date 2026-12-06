// ActionExecutor — the one interface every action implementation provides to the runner (ADR 0023 §3, §5).

import Foundation

/// What an executor sees: the action, the event it received, the assembled PRD §6.1 template context and
/// the run it belongs to (ADR 0023 §2).
public struct ExecutionInput: Sendable {
    public var flow: Flow
    public var action: Action
    /// The parent execution's output, or the trigger event (PRD §6).
    public var event: JSONValue
    /// The template context: path outputs by slug, `trigger`, `flow`, `now`, `env`, `credentials` (PRD §6.1,
    /// ADR 0023 §2). Executors render config fields with `Template.renderValue(_:context:)`.
    public var context: [String: JSONValue]
    public var run: Run
    /// 1 on the first attempt, then one more per `on_error: retry` attempt (ADR 0023 §3).
    public var attempt: Int
    /// The `action_executions.id` of this attempt, which a pending approval records (ADR 0040 §3).
    public var executionID: ExecutionID

    public init(
        flow: Flow,
        action: Action,
        event: JSONValue,
        context: [String: JSONValue],
        run: Run,
        attempt: Int,
        executionID: ExecutionID = ExecutionID()
    ) {
        self.flow = flow
        self.action = action
        self.event = event
        self.context = context
        self.run = run
        self.attempt = attempt
        self.executionID = executionID
    }
}

/// What an executor returns (PRD §7; ADR 0023 §3; ADR 0040 §3): the emitted event and the output port it
/// leaves on, or a suspension — the run pauses `waiting` until ``RunCoordinator/resume(runID:decision:executionID:)``.
public enum ExecutionResult: Sendable, Hashable {
    /// The action finished: `port` is `.default` for every type but `condition` (`.true` / `.false`,
    /// PRD §7.2 A3) and `approval` (`.approved` / `.denied`, ADR 0040 §2).
    case completed(output: JSONValue, port: Port)
    /// The action posted a question and the run pauses (ADR 0040 §3). Only the Approval executor returns it.
    case suspended(ApprovalHandle)

    /// A completed result — how every executor but Approval builds its return value.
    public init(output: JSONValue, port: Port = .default) {
        self = .completed(output: output, port: port)
    }

    /// The emitted event; `null` for a suspension.
    public var output: JSONValue {
        switch self {
        case let .completed(output, _): output
        case .suspended: .null
        }
    }

    /// The output port; `.default` for a suspension.
    public var port: Port {
        switch self {
        case let .completed(_, port): port
        case .suspended: .default
        }
    }

    /// The handle of a suspension; `nil` for a completed result.
    public var suspension: ApprovalHandle? {
        if case let .suspended(handle) = self {
            return handle
        }
        return nil
    }
}

/// The error an executor throws (PRD §7 error events; ADR 0023 §3). The runner turns it into a `RunError`
/// carrying the action's slug; `TemplateError` thrown by an executor is mapped to `template_error`.
public struct ActionError: Error, Sendable, Hashable {
    /// A stable snake_case code (`device_unreachable`, `http_error`, `invalid_config`, …).
    public var code: String
    /// Human-readable; never includes context values (ADR 0022 §7).
    public var message: String
    /// Extra members of the error object beside `code`, `message` and `action` (ADR 0042 §2: a Run Command that ran
    /// adds `exit_code`, `stderr`, `duration_ms`). `nil` for every other executor. Never a context value or a secret.
    public var details: [String: JSONValue]?

    public init(code: String, message: String, details: [String: JSONValue]? = nil) {
        self.code = code
        self.message = message
        self.details = details
    }

    /// Codes the runner itself produces (ADR 0023 §3–§5).
    public enum RunnerCode {
        public static let templateError = "template_error"
        public static let timeout = "timeout"
        public static let cancelled = "cancelled"
        public static let appRestart = "app_restart"
        public static let flowCycle = "flow_cycle"
        public static let flowDepthExceeded = "flow_depth_exceeded"
        public static let executorUnavailable = "executor_unavailable"
        public static let invalidConfig = "invalid_config"
        /// Send to Flow names a slug no Flow has (ADR 0006).
        public static let flowNotFound = "flow_not_found"
        /// Send to Flow targets a Flow with no enabled trigger (ADR 0023 §4 "Payload delivery").
        public static let flowNoTrigger = "flow_no_trigger"
        /// A Send to Flow `wait` child ended `failed` or `aborted` (ADR 0023 §4).
        public static let flowFailed = "flow_failed"
        /// A Condition `matches_regex` pattern rendered at run time does not compile (PRD §7.2 A3).
        public static let invalidRegex = "invalid_regex"
        /// An executor threw something other than `ActionError`, `TemplateError` or `CancellationError`.
        public static let executorFailed = "executor_failed"
        /// A `waiting` run's stored tree does not match its Flow snapshot, so it cannot resume (ADR 0040 §3).
        public static let resumeFailed = "resume_failed"
        /// ``RunCoordinator/resume(runID:decision:executionID:)`` or
        /// ``RunCoordinator/cancelWaiting(_:reason:executionID:)`` on a run
        /// that is not `waiting` (unknown, finished, or already resuming).
        public static let runNotWaiting = "run_not_waiting"
    }
}

/// One action type's implementation (ADR 0023 §5). Implementations live where their frameworks do: Condition,
/// Transform, Delay and Send to Flow in `FlowEngine`; Store in `FlowStore`; Device Action in `DeviceKit`;
/// HTTP Request and Notify in the app layer.
public protocol ActionExecutor: Sendable {
    /// Runs the action once. Throw `ActionError` (or `TemplateError`) to fail the attempt; honour task
    /// cancellation — the runner cancels the task on timeout and on run cancellation (ADR 0023 §3–§4).
    func execute(_ input: ExecutionInput) async throws -> ExecutionResult
}

/// The executors the runner dispatches to, by action type (ADR 0023 §5). A type with no executor fails with
/// `executor_unavailable`.
public struct ActionExecutors: Sendable {
    private var byType: [ActionType: any ActionExecutor] = [:]

    public init() {}

    public subscript(type: ActionType) -> (any ActionExecutor)? {
        byType[type]
    }

    public mutating func register(_ executor: any ActionExecutor, for type: ActionType) {
        byType[type] = executor
    }

    public var registeredTypes: Set<ActionType> {
        Set(byType.keys)
    }
}

/// What the runner needs from outside the engine to assemble a context (ADR 0023 §2): the `env` root, the
/// credential names for the opaque `credentials` placeholders and the home names for `flow.home` (ADR 0041 §5).
public protocol RunEnvironment: Sendable {
    /// `{ "timezone", "sunrise", "sunset" }` for `now` (PRD §6.1).
    func environment(at now: Date) async -> JSONValue
    /// `env` for a run of a Flow in `home` (`nil`: no home): `sunrise` / `sunset` come from that home's effective
    /// location (its own, else Settings › General; ADR 0041 open question 1). The runner calls this one.
    func environment(at now: Date, home: HomeID?) async -> JSONValue
    /// Every credential name the Keychain lists (ADR 0019); values are never returned.
    func credentialNames() async -> [String]
    /// The display name of the home `id` (`flow.home`, ADR 0041 §5), or `nil` when it is not known.
    func homeName(of id: HomeID) async -> String?
}

public extension RunEnvironment {
    /// An environment written before homes: the same `env` for every home.
    func environment(at now: Date, home _: HomeID?) async -> JSONValue {
        await environment(at: now)
    }

    /// No home names: `flow.home` renders `null`. An environment that knows the homes implements it.
    func homeName(of _: HomeID) async -> String? {
        nil
    }
}

/// The placeholder the context holds for a credential; only sending executors resolve it (ADR 0023 §2).
///
/// A placeholder is `$credential:<nonce>:<name>`, where the nonce is 128 random bits (32 hex digits) minted
/// for the run. A sending executor resolves only the exact placeholders its own context's `credentials` object
/// holds (`trusted(in:)`), so text that arrives from data — a webhook body, a feed title, a device name — and
/// happens to read `$credential:token` (or carries another run's nonce) stays literal text (ADR 0023 §2,
/// 2026-11-15 note).
public enum CredentialPlaceholder {
    public static let prefix = "$credential:"
    /// Hex digits in a nonce.
    public static let nonceLength = 32

    /// A fresh 128-bit nonce as 32 lowercase hex digits.
    public static func makeNonce() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0 ..< 2).map { _ in
            let hex = String(generator.next() as UInt64, radix: 16)
            return String(repeating: "0", count: 16 - hex.count) + hex
        }.joined()
    }

    /// The placeholder for `name` under `nonce`; a fresh nonce when none is given.
    public static func placeholder(for name: String, nonce: String = makeNonce()) -> JSONValue {
        .string(prefix + nonce + ":" + name)
    }

    /// The credential name a placeholder string stands for, or `nil` for any other string (a bare
    /// `$credential:<name>` included).
    public static func name(in value: JSONValue) -> String? {
        guard let text = value.stringValue, text.hasPrefix(prefix) else { return nil }
        let rest = text.dropFirst(prefix.count)
        let nonce = rest.prefix(nonceLength)
        guard nonce.count == nonceLength, nonce.allSatisfy(\.isHexDigit),
              rest.dropFirst(nonceLength).first == ":"
        else { return nil }
        let name = rest.dropFirst(nonceLength + 1)
        return name.isEmpty ? nil : String(name)
    }

    /// The placeholders a sending executor may resolve, placeholder text → credential name: the members of
    /// `context["credentials"]` whose value is a well-formed placeholder for that member's own name.
    public static func trusted(in context: [String: JSONValue]) -> [String: String] {
        guard let members = context["credentials"]?.objectValue else { return [:] }
        var trusted: [String: String] = [:]
        for (name, value) in members where Self.name(in: value) == name {
            if let text = value.stringValue {
                trusted[text] = name
            }
        }
        return trusted
    }
}
