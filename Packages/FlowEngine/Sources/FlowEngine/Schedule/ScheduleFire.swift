// ScheduleFire and ScheduleError — what the Scheduler hands out and what it rejects (PRD §7.1 T2, ADR 0024).

import Foundation

/// One firing of a Schedule trigger, handed to the Scheduler's handler, which starts the Run through
/// `RunCoordinator.start` (ADR 0023 §5).
public struct ScheduleFire: Sendable, Hashable {
    public var flowID: FlowID
    public var actionID: ActionID
    public var slug: Slug
    /// The occurrence's own instant; for a caught-up occurrence, the original instant (ADR 0024).
    public var scheduledFor: Date
    /// When the scheduler fired it.
    public var firedAt: Date
    /// The trigger event `{ "scheduled_for", "fired_at", "mode" }`, dates as ISO-8601 in the schedule's zone
    /// (PRD §7.1 T2 "Emits", ADR 0024 "Emitted event").
    public var event: JSONValue

    public init(flowID: FlowID, actionID: ActionID, slug: Slug, scheduledFor: Date, firedAt: Date, event: JSONValue) {
        self.flowID = flowID
        self.actionID = actionID
        self.slug = slug
        self.scheduledFor = scheduledFor
        self.firedAt = firedAt
        self.event = event
    }

    /// Builds the event for `mode`, formatting both instants in `timeZone`.
    static func event(scheduledFor: Date, firedAt: Date, mode: String, timeZone: TimeZone) -> JSONValue {
        let style = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: timeZone)
        return [
            "scheduled_for": .string(scheduledFor.formatted(style)),
            "fired_at": .string(firedAt.formatted(style)),
            "mode": .string(mode),
        ]
    }
}

/// A Schedule config the Scheduler cannot register; the issues surface as `invalid_config` (ADR 0024).
public struct ScheduleError: Error, Sendable, Hashable {
    public var issues: [ConfigIssue]

    public init(issues: [ConfigIssue]) {
        self.issues = issues
    }
}
