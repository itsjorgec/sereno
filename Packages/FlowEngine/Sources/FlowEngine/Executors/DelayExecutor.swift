// DelayExecutor — A5 Delay (PRD §5.3, §7.2 A5; ADR 0023 §4; ADR 0024 clock injection).

import Foundation

/// Waits on the injected clock for `duration` (a ``DurationLiteral``, or a template rendering to one) or
/// until the `until` instant (ISO-8601; a template allowed), then emits `{ "delayed_ms", "resumed_at" }`
/// (PRD §7.2 A5). The sleep is cancellable: cancelling the run ends it with `cancelled` (ADR 0023 §4). An
/// `until` in the past resumes at once. A run cut short by an app restart is `aborted: app_restart` (§4).
public struct DelayExecutor: ActionExecutor {
    private let clock: any SchedulerClock

    public init(clock: any SchedulerClock) {
        self.clock = clock
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let config = try ActionError.decode(DelayConfig.self, from: input.action)
        let start = await clock.now
        let deadline = try Self.deadline(config.wait, from: start, context: input.context)
        try await clock.sleep(until: deadline)
        let resumed = await clock.now
        let delayed = max(0, resumed.timeIntervalSince(start) * 1000).rounded()
        return ExecutionResult(output: ["delayed_ms": .number(delayed), "resumed_at": .string(RunTime.iso(resumed))])
    }

    static func deadline(
        _ wait: DelayConfig.Wait,
        from start: Date,
        context: [String: JSONValue]
    ) throws -> Date {
        switch wait {
        case let .duration(literal):
            return start.addingTimeInterval(literal.seconds)
        case let .durationTemplate(source):
            let rendered = try Template.render(source, context: context)
            do {
                return try start.addingTimeInterval(DurationLiteral(rendered).seconds)
            } catch {
                throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: "duration " + error.message)
            }
        case let .until(field):
            let rendered = field.isTemplate ? try Template.render(field.raw, context: context) : .string(field.raw)
            guard let text = rendered.stringValue, let instant = DelayConfig.instant(text) else {
                throw ActionError(
                    code: ActionError.RunnerCode.invalidConfig,
                    message: "until must render to an ISO-8601 time such as 2026-09-30T18:30:00Z."
                )
            }
            return instant
        }
    }
}
