// PureExecutors — the registry of FlowEngine's own executors (ADR 0023 §5).

public extension ActionExecutors {
    /// Condition, Transform and Delay (PRD §7.2 A3–A5). Send to Flow is attached by ``RunCoordinator``, which
    /// it needs; Store, Device Action, HTTP Request and Notify are registered by their own packages
    /// (ADR 0023 §5).
    static func pure(clock: any SchedulerClock) -> ActionExecutors {
        var executors = ActionExecutors()
        executors.register(ConditionExecutor(), for: .condition)
        executors.register(TransformExecutor(), for: .transform)
        executors.register(DelayExecutor(clock: clock), for: .delay)
        return executors
    }
}
