// RuntimeEvent — what the runtime's observing RunStore reports as runs happen (ADR 0026 §6, `--run-fixture`), and
// stored Flows the runtime itself changed.

import FlowEngine
import Foundation

/// One run-history write, as the observing `RunStore` saw it, or a change the runtime made to stored Flows; the App
/// prints these as `runtime:` lines.
public enum RuntimeEvent: Sendable, Hashable {
    case runStarted(Run, flowSlug: String)
    case runFinished(Run, flowSlug: String)
    case executionStarted(ActionExecution, flowSlug: String)
    case executionFinished(ActionExecution, flowSlug: String)
    /// A `RunStore` write threw; `operation` names the call, `message` the error.
    case storeWriteFailed(operation: String, message: String)
    /// The runtime changed these stored Flows outside the editor and re-registered their triggers: the ADR 0034 §7
    /// legacy capability rewrite, run again when a device cached as `unknown` arrived with its type. A view holding
    /// one of them reloads it from the store (the open editor takes the rewritten slugs, keeping its own edits).
    case flowsChangedInStore([FlowID])
    /// The custom capability alias table changed (saved, removed, imported or restored; ADR 0037 §7) and the hub
    /// already holds the new one: views showing device capabilities or the Settings pane reload. Carries nothing:
    /// alias names are the owner's text and never reach an event line.
    case capabilityAliasesChanged
    /// The MCP server's state or call counters changed (ADR 0039 §5): Settings › MCP reads `status.mcp` again.
    /// Carries nothing: never a tool argument, a result or the token.
    case mcpChanged
    /// Approvals changed (ADR 0040 §9): a question was asked, answered, timed out or cancelled, a channel was saved
    /// or deleted, or the approvals listener changed state. Views read `status.approvals` or the channel list again.
    /// Carries nothing: never a token, an id, a responder or the question's text.
    case approvalsChanged
    /// The command catalog changed (ADR 0042 §3): an approval was stored or revoked, a run started or ended, an
    /// abandoned run exited, or a scan found the folder different. Settings › Commands, the inspector and the import
    /// sheet read `commandCatalog()` again. Carries nothing: never a slug, a hash or output.
    case commandsChanged

    /// One console line (no prefix): status, slugs and the error code; never a payload (ADR 0022 §7).
    public var consoleLine: String {
        switch self {
        case let .runStarted(run, flow):
            return "run started flow=\(flow) run=\(run.id) depth=\(run.depth)"
        case let .runFinished(run, flow) where run.status == .waiting:
            return "run waiting flow=\(flow) run=\(run.id)"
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
        case let .flowsChangedInStore(ids):
            return "flows changed in store count=\(ids.count)"
        case .capabilityAliasesChanged:
            return "capability aliases changed"
        case .mcpChanged:
            return "mcp changed"
        case .approvalsChanged:
            return "approvals changed"
        case .commandsChanged:
            return "commands changed"
        }
    }
}
