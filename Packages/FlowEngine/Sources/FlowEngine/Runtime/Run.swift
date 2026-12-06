// Run — one execution of a Flow from a trigger (PRD §6, §9.1 `runs`; ADR 0023 §1, §6).

import Foundation

/// The identity of a run (PRD §9.1 `runs.id`). Encodes as the UUID string.
public struct RunID: Sendable, Hashable, Codable, CustomStringConvertible {
    public let uuid: UUID

    public init() {
        uuid = UUID()
    }

    public init(uuid: UUID) {
        self.uuid = uuid
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let uuid = UUID(uuidString: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid run id"))
        }
        self.uuid = uuid
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(uuid.uuidString)
    }

    public var description: String {
        uuid.uuidString
    }
}

/// The state of a run (PRD §9.1 `runs.status`, DESIGN §9 run rows).
public enum RunStatus: String, Sendable, Hashable, Codable, CaseIterable {
    /// Executions are still being processed.
    case running
    /// Every execution finished; failed executions with `on_error: continue` do not change this (ADR 0023 §3).
    case succeeded
    /// An execution failed under `on_error: stop`, or the trigger execution failed (ADR 0023 §3).
    case failed
    /// Ended by the app: cancelled by the user, or found `running` at launch (`app_restart`, PRD §7.2 A5).
    case aborted
    /// Paused at an Approval: holds no runner slot, survives a relaunch and resumes by completing its stored
    /// tree (ADR 0040 §3). Not final; a relaunch leaves it alone.
    case waiting
}

/// The error event body PRD §7 defines: `{ "error": { "code", "message", "action" } }`.
public struct RunError: Sendable, Hashable, Codable {
    /// A stable snake_case code (`template_error`, `timeout`, `cancelled`, `app_restart`, `flow_cycle`,
    /// `executor_unavailable`, or an executor's own code).
    public var code: String
    /// Human-readable, never containing context values (ADR 0022 §7).
    public var message: String
    /// The action that failed, when there is one.
    public var action: Slug?
    /// Extra members of the error object (``ActionError/details``; ADR 0042 §2 `exit_code`, `stderr`,
    /// `duration_ms`). `nil` for almost every error; `code`, `message` and `action` always win over a detail of the
    /// same name.
    public var details: [String: JSONValue]?

    public init(code: String, message: String, action: Slug? = nil, details: [String: JSONValue]? = nil) {
        self.code = code
        self.message = message
        self.action = action
        self.details = details
    }

    /// The event delivered on the `error` port and stored as the execution's error (PRD §7).
    public var event: JSONValue {
        var body: [String: JSONValue] = details ?? [:]
        body["code"] = .string(code)
        body["message"] = .string(message)
        body["action"] = nil
        if let action {
            body["action"] = .string(action.rawValue)
        }
        return .object(["error": .object(body)])
    }
}

/// One run of a Flow: the `runs` row (PRD §9.1) plus the Send to Flow lineage ADR 0006 bounds.
public struct Run: Sendable, Hashable, Codable, Identifiable {
    public var id: RunID
    public var flowID: FlowID
    /// `Flow.version` at the time the run started, so history survives later edits (PRD §9.1).
    public var flowVersion: Int
    /// The trigger action's identity; `nil` for a run started by Send to Flow or "Re-run with this event".
    public var triggerActionID: ActionID?
    public var status: RunStatus
    public var startedAt: Date
    public var finishedAt: Date?
    /// The error that ended a `failed` or `aborted` run.
    public var error: RunError?
    /// The run that started this one through Send to Flow, if any (ADR 0006).
    public var parentRunID: RunID?
    /// Send to Flow call depth: 0 for a triggered run, parent + 1 for a child; ADR 0006 caps it at 8.
    public var depth: Int

    public init(
        id: RunID = RunID(),
        flowID: FlowID,
        flowVersion: Int,
        triggerActionID: ActionID? = nil,
        status: RunStatus = .running,
        startedAt: Date,
        finishedAt: Date? = nil,
        error: RunError? = nil,
        parentRunID: RunID? = nil,
        depth: Int = 0
    ) {
        self.id = id
        self.flowID = flowID
        self.flowVersion = flowVersion
        self.triggerActionID = triggerActionID
        self.status = status
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.error = error
        self.parentRunID = parentRunID
        self.depth = depth
    }

    /// ADR 0006: a Flow cannot be nested deeper than this through Send to Flow.
    public static let maxDepth = 8
}
