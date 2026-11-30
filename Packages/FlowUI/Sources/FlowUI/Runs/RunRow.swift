// RunRow — one row of the runs list and the pure text rules behind it (DESIGN §9 "Run row", D-21): start time
// formats, the trigger label ("Run from …", "Run now"), and the duration that ticks while the run is live.

import FlowEngine
import Foundation

/// A run as the list shows it: the stored `Run` plus what its executions tell about it.
public struct RunRow: Identifiable, Sendable, Hashable {
    public var run: Run
    /// The event the run's trigger received (the root execution's input); `nil` until it is known.
    public var triggerEvent: JSONValue?
    /// The slug the root execution recorded, for a trigger that no longer exists in the Flow.
    public var triggerSlug: Slug?
    /// The action types that executed in the run (D-25).
    public var actionTypes: Set<ActionType>

    public var id: RunID {
        run.id
    }

    public init(run: Run, triggerEvent: JSONValue? = nil, triggerSlug: Slug? = nil, actionTypes: Set<ActionType> = []) {
        self.run = run
        self.triggerEvent = triggerEvent
        self.triggerSlug = triggerSlug
        self.actionTypes = actionTypes
    }

    /// The row built from the run's stored executions.
    public init(run: Run, executions: [ActionExecution]) {
        let root = executions.first { $0.runID == run.id && $0.parentExecutionID == nil }
        self.init(
            run: run,
            triggerEvent: root?.input,
            triggerSlug: root?.actionSlug,
            actionTypes: Set(executions.filter { $0.runID == run.id }.map(\.actionType))
        )
    }

    /// Folds a finished execution reported live (`RuntimeEvent.executionFinished`) into the row.
    mutating func fold(_ execution: ActionExecution) {
        guard execution.runID == run.id else { return }
        actionTypes.insert(execution.actionType)
        if execution.parentExecutionID == nil {
            triggerEvent = execution.input
            triggerSlug = execution.actionSlug
        }
    }

    /// The run's wall-clock duration; a running run's grows with `now` (DESIGN §9: "ticks live").
    public func durationMilliseconds(now: Date) -> Double {
        let end = run.finishedAt ?? (run.status == .running ? now : run.startedAt)
        return max(0, end.timeIntervalSince(run.startedAt) * 1000)
    }
}

/// Text rules for run rows (D-21).
public enum RunRowText {
    /// The primary line: "7:42 PM" today, "Yesterday 10:10 PM", "Sep 15, 10:03 PM" (and the year when it is not
    /// the current one). `calendar` carries the time zone.
    public static func startTime(_ date: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        let time = clock(date, calendar: calendar, locale: locale)
        if calendar.isDate(date, inSameDayAs: now) {
            return time
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "Yesterday \(time)"
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return normalized(date.formatted(style)) + ", " + time
    }

    /// "7:42 PM" in the locale's short time style; the narrow no-break space ICU puts before the day period is
    /// shown as a plain space, as DESIGN §9 writes it.
    static func clock(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        let style = Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone
        )
        return normalized(date.formatted(style))
    }

    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// The trigger part of the secondary line. A run stamped `"run_from": "<slug>"` by "Run from here" reads
    /// "Run from <action name>"; a `"synthetic": true` event (the toolbar Run) reads "Run now"; otherwise the
    /// trigger action's current name, else the recorded slug, else "Send to Flow" for a child run.
    public static func trigger(_ row: RunRow, flow: Flow?) -> String {
        if let from = row.triggerEvent?["run_from"]?.stringValue {
            let name = Slug(rawValue: from).flatMap { flow?.action($0)?.name } ?? from
            return "Run from \(name)"
        }
        if row.triggerEvent?["synthetic"]?.boolValue == true {
            return "Run now"
        }
        if let id = row.run.triggerActionID, let action = flow?.actions.first(where: { $0.id == id }) {
            return action.name
        }
        if let slug = row.triggerSlug {
            return flow?.action(slug)?.name ?? slug.rawValue
        }
        return row.run.parentRunID == nil ? "Trigger" : "Send to Flow"
    }

    /// "<trigger> · <duration>".
    public static func secondary(_ row: RunRow, flow: Flow?, now: Date) -> String {
        trigger(row, flow: flow) + " · " + CanvasRunStyle.durationText(row.durationMilliseconds(now: now))
    }

    /// The run status as a word (summary line, VoiceOver).
    public static func status(_ status: RunStatus) -> String {
        switch status {
        case .running: "Running"
        case .succeeded: "Succeeded"
        case .failed: "Failed"
        case .aborted: "Aborted"
        case .waiting: "Waiting"
        }
    }
}
