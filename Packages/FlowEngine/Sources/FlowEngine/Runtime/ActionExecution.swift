// ActionExecution — one node of a run's execution tree (PRD §6, §9.1 `action_executions`; ADR 0023 §1, §6).

import Foundation

/// The identity of an execution (PRD §9.1 `action_executions.id`). Encodes as the UUID string.
public struct ExecutionID: Sendable, Hashable, Codable, CustomStringConvertible {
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
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Invalid execution id"
            ))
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

/// The state of one execution (PRD §9.1 `action_executions.status`, DESIGN §9 step badges).
public enum ExecutionStatus: String, Sendable, Hashable, Codable, CaseIterable {
    case running
    case succeeded
    /// The executor threw and retries (if any) are exhausted; `error` is set (ADR 0023 §3).
    case failed
    /// Cancelled with its run.
    case cancelled
    /// An Approval that posted its question and pauses the run (ADR 0040 §3); `finishedAt` and `output` stay
    /// `nil` until the run resumes and the execution becomes `succeeded`.
    case waiting
}

/// One execution of one action within a run — one `action_executions` row (PRD §9.1) plus the tree links
/// the runs drawer needs to show the executed path (DESIGN §9; ADR 0023 §1).
public struct ActionExecution: Sendable, Hashable, Codable, Identifiable {
    public var id: ExecutionID
    public var runID: RunID
    public var actionID: ActionID
    /// The action's slug at the time of the run (slugs are renamable; ids are not, PRD §9.1).
    public var actionSlug: Slug
    /// The action's type at the time of the run, so history survives deleting the action (PRD §9.1).
    public var actionType: ActionType
    /// The execution whose output this one received; `nil` for the trigger execution (ADR 0023 §1).
    public var parentExecutionID: ExecutionID?
    /// The parent's output port this execution was reached through; `nil` for the trigger execution.
    public var port: Port?
    public var status: ExecutionStatus
    /// The event this execution received (the parent's output, or the trigger event) (PRD §6).
    public var input: JSONValue
    /// The event this execution emitted; `nil` until it succeeds.
    public var output: JSONValue?
    public var error: RunError?
    public var startedAt: Date
    public var finishedAt: Date?
    /// 1 for the first attempt; each `on_error: retry` attempt is a new row with the next number (ADR 0023 §3).
    public var attempt: Int

    public init(
        id: ExecutionID = ExecutionID(),
        runID: RunID,
        actionID: ActionID,
        actionSlug: Slug,
        actionType: ActionType,
        parentExecutionID: ExecutionID? = nil,
        port: Port? = nil,
        status: ExecutionStatus = .running,
        input: JSONValue,
        output: JSONValue? = nil,
        error: RunError? = nil,
        startedAt: Date,
        finishedAt: Date? = nil,
        attempt: Int = 1
    ) {
        self.id = id
        self.runID = runID
        self.actionID = actionID
        self.actionSlug = actionSlug
        self.actionType = actionType
        self.parentExecutionID = parentExecutionID
        self.port = port
        self.status = status
        self.input = input
        self.output = output
        self.error = error
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.attempt = attempt
    }

    /// Wall-clock duration in milliseconds once finished (DESIGN §9 "Succeeded · 212 ms").
    public var durationMilliseconds: Double? {
        finishedAt.map { $0.timeIntervalSince(startedAt) * 1000 }
    }
}
