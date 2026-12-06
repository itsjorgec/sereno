// RunRecord, ActionExecutionRecord — run history rows (PRD §9.1, §11.8; ADR 0023 §6).
import FlowEngine
import Foundation
import GRDB

/// One row of `runs` (PRD §9.1, plus v002's `parent_run_id` and `depth`, ADR 0006).
public struct RunRecord: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "runs"

    public var id: String
    public var flowID: String
    public var flowVersion: Int
    public var triggerActionID: String?
    public var status: String
    /// ISO-8601 text (``StoreTimestamp``).
    public var startedAt: String
    /// ISO-8601 text (``StoreTimestamp``); `NULL` while running.
    public var finishedAt: String?
    /// `{ "code", "message", "action"? }` — the body of PRD §7's error event.
    public var error: JSONValue?
    public var parentRunID: String?
    public var depth: Int

    enum CodingKeys: String, CodingKey {
        case id, status, error, depth
        case flowID = "flow_id"
        case flowVersion = "flow_version"
        case triggerActionID = "trigger_action_id"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case parentRunID = "parent_run_id"
    }

    /// The row for `run`.
    public init(_ run: Run) {
        id = run.id.description
        flowID = run.flowID.description
        flowVersion = run.flowVersion
        triggerActionID = run.triggerActionID?.description
        status = run.status.rawValue
        startedAt = StoreTimestamp.string(from: run.startedAt)
        finishedAt = run.finishedAt.map(StoreTimestamp.string(from:))
        error = run.error?.storedJSON
        parentRunID = run.parentRunID?.description
        depth = run.depth
    }

    /// The model value; timestamps come back at millisecond precision (``StoreTimestamp``).
    public func toRun() throws -> Run {
        let table = Self.databaseTableName
        return try Run(
            id: RunID(uuid: StoredValue.uuid(id, table, "id")),
            flowID: FlowID(uuid: StoredValue.uuid(flowID, table, "flow_id")),
            flowVersion: flowVersion,
            triggerActionID: triggerActionID
                .map { try ActionID(uuid: StoredValue.uuid($0, table, "trigger_action_id")) },
            status: StoredValue.value(RunStatus.self, status, table, "status"),
            startedAt: StoredValue.date(startedAt, table, "started_at"),
            finishedAt: finishedAt.map { try StoredValue.date($0, table, "finished_at") },
            error: error.map(RunError.init(storedJSON:)),
            parentRunID: parentRunID.map { try RunID(uuid: StoredValue.uuid($0, table, "parent_run_id")) },
            depth: depth
        )
    }
}

/// One row of `action_executions` (PRD §9.1, plus v002's tree links, slug and type; ADR 0023 §6).
///
/// `input`, `output` and `error` pass through ``PayloadTruncation`` on the way in: a payload whose JSON text
/// exceeds 256 KB is replaced by `{ "$truncated": true, "bytes": n }` (PRD §9.1).
public struct ActionExecutionRecord: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "action_executions"

    public var id: String
    public var runID: String
    public var actionID: String
    /// The slug at run time; `NULL` only for pre-v002 rows whose action no longer exists.
    public var actionSlug: String?
    /// The ``ActionType`` raw value at run time (PRD §11.8 "action type" filter); `NULL` only for pre-v002
    /// rows whose action no longer exists.
    public var actionType: String?
    public var parentExecutionID: String?
    public var port: String?
    public var status: String
    public var input: JSONValue?
    public var output: JSONValue?
    public var error: JSONValue?
    /// ISO-8601 text (``StoreTimestamp``).
    public var startedAt: String
    /// ISO-8601 text (``StoreTimestamp``); `NULL` while running.
    public var finishedAt: String?
    public var attempt: Int

    enum CodingKeys: String, CodingKey {
        case id, port, status, input, output, error, attempt
        case runID = "run_id"
        case actionID = "action_id"
        case actionSlug = "action_slug"
        case actionType = "action_type"
        case parentExecutionID = "parent_execution_id"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }

    /// The row for `execution`, truncating each payload over `payloadLimit` bytes (PRD §9.1).
    public init(_ execution: ActionExecution, payloadLimit: Int = PayloadTruncation.limitBytes) {
        id = execution.id.description
        runID = execution.runID.description
        actionID = execution.actionID.description
        actionSlug = execution.actionSlug.rawValue
        actionType = execution.actionType.rawValue
        parentExecutionID = execution.parentExecutionID?.description
        port = execution.port?.rawValue
        status = execution.status.rawValue
        input = PayloadTruncation.truncate(execution.input, limitBytes: payloadLimit)
        output = execution.output.map { PayloadTruncation.truncate($0, limitBytes: payloadLimit) }
        error = execution.error.map { PayloadTruncation.truncate($0.storedJSON, limitBytes: payloadLimit) }
        startedAt = StoreTimestamp.string(from: execution.startedAt)
        finishedAt = execution.finishedAt.map(StoreTimestamp.string(from:))
        attempt = execution.attempt
    }

    /// The model value. Pre-v002 rows whose action was deleted have no slug or type: the slug reads as
    /// ``Slug/fallback`` and the type as ``ActionType/transform``, a neutral non-trigger type.
    public func toExecution() throws -> ActionExecution {
        let table = Self.databaseTableName
        return try ActionExecution(
            id: ExecutionID(uuid: StoredValue.uuid(id, table, "id")),
            runID: RunID(uuid: StoredValue.uuid(runID, table, "run_id")),
            actionID: ActionID(uuid: StoredValue.uuid(actionID, table, "action_id")),
            actionSlug: actionSlug.map { try StoredValue.slug($0, table, "action_slug") } ?? .fallback,
            actionType: actionType.map { try StoredValue.value(ActionType.self, $0, table, "action_type") }
                ?? .transform,
            parentExecutionID: parentExecutionID.map {
                try ExecutionID(uuid: StoredValue.uuid($0, table, "parent_execution_id"))
            },
            port: port.map { try StoredValue.value(Port.self, $0, table, "port") },
            status: StoredValue.value(ExecutionStatus.self, status, table, "status"),
            input: input ?? .null,
            output: output,
            error: error.map(RunError.init(storedJSON:)),
            startedAt: StoredValue.date(startedAt, table, "started_at"),
            finishedAt: finishedAt.map { try StoredValue.date($0, table, "finished_at") },
            attempt: attempt
        )
    }
}

// MARK: - RunError ⇄ JSON

extension RunError {
    /// The code a stored error reads back with when it was replaced by the truncation marker or is not an
    /// error object at all.
    static let unreadableCode = "payload_truncated"

    /// `{ "code", "message", "action"? }` — the inner object of PRD §7's error event (``RunError/event``).
    var storedJSON: JSONValue {
        event["error"] ?? .null
    }

    /// Reads ``storedJSON`` back. Anything else (a truncation marker) becomes a `payload_truncated` error
    /// rather than a failure, so one oversized row cannot make a whole run unreadable.
    init(storedJSON json: JSONValue) {
        guard let code = json["code"]?.stringValue, let message = json["message"]?.stringValue else {
            self.init(code: Self.unreadableCode, message: "The stored error could not be read (it was truncated).")
            return
        }
        // Members beside code / message / action are the error's details (ADR 0042 §2 `exit_code`, `stderr`, …).
        let details = (json.objectValue ?? [:]).filter { !["code", "message", "action"].contains($0.key) }
        self.init(
            code: code,
            message: message,
            action: json["action"]?.stringValue.flatMap(Slug.init(rawValue:)),
            details: details.isEmpty ? nil : details
        )
    }
}
