// RuntimeEvent — what the runtime's observing RunStore reports as runs happen (ADR 0026 §6, `--run-fixture`).

import FlowEngine
import Foundation

/// One run-history write, as the observing `RunStore` saw it; the App prints these as `runtime:` lines.
public enum RuntimeEvent: Sendable, Hashable {
    case runStarted(Run, flowSlug: String)
    case runFinished(Run, flowSlug: String)
    case executionStarted(ActionExecution, flowSlug: String)
    case executionFinished(ActionExecution, flowSlug: String)
    /// A `RunStore` write threw; `operation` names the call, `message` the error.
    case storeWriteFailed(operation: String, message: String)

    /// One console line (no prefix): status, slugs and the error code; never a payload (ADR 0022 §7).
    public var consoleLine: String {
        switch self {
        case let .runStarted(run, flow):
            return "run started flow=\(flow) run=\(run.id) depth=\(run.depth)"
        case let .runFinished(run, flow):
            let error = run.error.map { " error=\($0.code)" + ($0.action.map { "@\($0)" } ?? "") } ?? ""
            let millis = run.finishedAt.map { " duration_ms=\(Int($0.timeIntervalSince(run.startedAt) * 1000))" } ?? ""
            return "run finished flow=\(flow) run=\(run.id) status=\(run.status.rawValue)\(error)\(millis)"
        case let .executionStarted(execution, flow):
            return "execution started flow=\(flow) action=\(execution.actionSlug) "
                + "type=\(execution.actionType.rawValue) attempt=\(execution.attempt)"
        case let .executionFinished(execution, flow):
            let error = execution.error.map { " error=\($0.code)" } ?? ""
            let millis = execution.durationMilliseconds.map { " duration_ms=\(Int($0))" } ?? ""
            let confirmed = execution.output?["confirmed_by"].map { " confirmed_by=\($0.stringValue ?? "null")" } ?? ""
            return "execution finished flow=\(flow) action=\(execution.actionSlug) "
                + "type=\(execution.actionType.rawValue) attempt=\(execution.attempt) "
                + "status=\(execution.status.rawValue)\(error)\(confirmed)\(millis)"
        case let .storeWriteFailed(operation, message):
            return "store write failed op=\(operation): \(message)"
        }
    }
}
