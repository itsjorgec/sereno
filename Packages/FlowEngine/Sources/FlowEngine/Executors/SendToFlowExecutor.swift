// SendToFlowExecutor — A8 Send to Flow (PRD §7.2 A8; ADR 0006; ADR 0023 §4; D-32).

/// Renders `payload` and starts the target Flow through
/// ``RunCoordinator/startChild(flowSlug:payload:parent:home:mode:)``
/// (PRD §7.2 A8), in the calling Flow's home only (ADR 0041 §3). `fire_and_forget` emits `{ "run_id" }` at once. `wait`
/// releases the run's limiter slot,
/// waits for the child and emits its return value (`null` when it has none); a child that ends `failed` or
/// `aborted` fails the action with `flow_failed`. The wait is bounded by the common `timeout_seconds`
/// (D-32); a timeout or a cancelled caller cancels the child.
///
/// ``RunCoordinator`` attaches one of these to every run when its caller registers no `send_to_flow` executor.
///
/// A `wait`ed child that pauses at an Approval keeps the caller waiting until `timeout_seconds`, which then
/// fails with `flow_failed` instead of `timeout`; the child stays `waiting` (ADR 0040 §3).
public struct SendToFlowExecutor: ActionExecutor, TimeoutExplaining {
    private let coordinator: RunCoordinator

    public init(coordinator: RunCoordinator) {
        self.coordinator = coordinator
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let config = try ActionError.decode(SendToFlowConfig.self, from: input.action)
        let payload = try Template.renderValue(config.payload, context: input.context)
        let child = try await coordinator.startChild(
            flowSlug: config.targetFlow,
            payload: payload,
            parent: input.run,
            home: input.flow.homeID,
            mode: config.mode
        )
        guard config.mode == .wait else {
            return ExecutionResult(output: ["run_id": .string(child.description)])
        }
        let outcome = await coordinator.waitForChild(child)
        try Task.checkCancellation()
        guard let outcome, outcome.run.status == .succeeded else {
            let code = outcome?.run.error?.code ?? ActionError.RunnerCode.cancelled
            throw ActionError(
                code: ActionError.RunnerCode.flowFailed,
                message: "The Flow \(config.targetFlow) ended \(outcome?.run.status.rawValue ?? "aborted") (\(code))."
            )
        }
        return ExecutionResult(output: outcome.returnValue ?? .null)
    }

    func timeoutError(for input: ExecutionInput) async -> ActionError? {
        guard await coordinator.pausedChild(of: input.run.id) != nil else { return nil }
        let target = input.action.config["target_flow"]?.stringValue ?? "?"
        return ActionError(
            code: ActionError.RunnerCode.flowFailed,
            message: "The Flow \(target) is waiting for an approval and did not return in time."
        )
    }
}
