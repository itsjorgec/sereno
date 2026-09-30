// ExecutorTestSupport — builds an ExecutionInput for executor unit tests (ADR 0023 §5).

@testable import FlowEngine
import Foundation

enum ExecutorInput {
    static func make(
        _ type: ActionType,
        _ config: [String: JSONValue],
        context: [String: JSONValue] = [:]
    ) -> ExecutionInput {
        let action = Action(slug: "subject", type: type, name: "Subject", config: config)
        let flow = Flow(slug: "unit", name: "Unit", actions: [action])
        let run = Run(flowID: flow.id, flowVersion: 1, startedAt: RunnerHarness.t0)
        return ExecutionInput(flow: flow, action: action, event: .null, context: context, run: run, attempt: 1)
    }
}
