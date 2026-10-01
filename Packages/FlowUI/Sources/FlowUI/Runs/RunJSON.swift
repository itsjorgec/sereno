// RunJSON — the "Copy run JSON" and step "Copy JSON" documents (DESIGN §9, D-27). Pure value assembly.

import FlowEngine
import Foundation

public enum RunJSON {
    public static let toastMessage = "Copied run JSON"

    /// `{ "run": { id, flow, status, started_at, finished_at, error }, "steps": [ … ] }`.
    public static func run(_ run: Run, flow: Flow?, steps: [RunStep]) -> JSONValue {
        [
            "run": [
                "id": .string(run.id.description),
                "flow": .string(flow?.name ?? run.flowID.description),
                "status": .string(run.status.rawValue),
                "started_at": .string(iso(run.startedAt)),
                "finished_at": run.finishedAt.map { .string(iso($0)) } ?? .null,
                "error": run.error.map(error) ?? .null,
            ],
            "steps": .array(steps.map(step)),
        ]
    }

    public static func step(_ step: RunStep) -> JSONValue {
        let execution = step.execution
        return [
            "slug": .string(step.slug.rawValue),
            "type": .string(execution.actionType.rawValue),
            "status": .string(execution.status.rawValue),
            "attempt": .number(Double(execution.attempt)),
            "duration_ms": execution.durationMilliseconds.map { .number($0.rounded()) } ?? .null,
            "input": execution.input,
            "output": execution.output ?? .null,
            "error": execution.error.map(error) ?? .null,
        ]
    }

    /// One step's `{ input, output, error }` (the step row's "Copy JSON").
    public static func stepIO(_ execution: ActionExecution) -> JSONValue {
        [
            "input": execution.input,
            "output": execution.output ?? .null,
            "error": execution.error.map(error) ?? .null,
        ]
    }

    private static func error(_ error: RunError) -> JSONValue {
        var object: [String: JSONValue] = ["code": .string(error.code), "message": .string(error.message)]
        if let action = error.action {
            object["action"] = .string(action.rawValue)
        }
        return .object(object)
    }

    private static func iso(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}
