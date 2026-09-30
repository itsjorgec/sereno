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

    public init(flow: Flow, action: Action, event: JSONValue, context: [String: JSONValue], run: Run, attempt: Int) {
        self.flow = flow
        self.action = action
        self.event = event
        self.context = context
        self.run = run
        self.attempt = attempt
    }
}

/// What an executor returns: the emitted event and the output port it leaves on (PRD §7; ADR 0023 §3).
public struct ExecutionResult: Sendable, Hashable {
    public var output: JSONValue
    /// `.default` for every type but `condition`, which picks `.true` or `.false` (PRD §7.2 A3).
    public var port: Port

    public init(output: JSONValue, port: Port = .default) {
        self.output = output
        self.port = port
    }
}

/// The error an executor throws (PRD §7 error events; ADR 0023 §3). The runner turns it into a `RunError`
/// carrying the action's slug; `TemplateError` thrown by an executor is mapped to `template_error`.
public struct ActionError: Error, Sendable, Hashable {
    /// A stable snake_case code (`device_unreachable`, `http_error`, `invalid_config`, …).
    public var code: String
    /// Human-readable; never includes context values (ADR 0022 §7).
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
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

/// What the runner needs from outside the engine to assemble a context (ADR 0023 §2): the `env` root and the
/// credential names for the opaque `credentials` placeholders.
public protocol RunEnvironment: Sendable {
    /// `{ "timezone", "sunrise", "sunset" }` for `now` (PRD §6.1).
    func environment(at now: Date) async -> JSONValue
    /// Every credential name the Keychain lists (ADR 0019); values are never returned.
    func credentialNames() async -> [String]
}

/// The placeholder the context holds for a credential; only sending executors resolve it (ADR 0023 §2).
public enum CredentialPlaceholder {
    public static let prefix = "$credential:"

    public static func placeholder(for name: String) -> JSONValue {
        .string(prefix + name)
    }

    /// The credential name a placeholder string stands for, or `nil` for any other string.
    public static func name(in value: JSONValue) -> String? {
        guard let text = value.stringValue, text.hasPrefix(prefix) else { return nil }
        return String(text.dropFirst(prefix.count))
    }
}
