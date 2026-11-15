// ScheduleConfig — the typed config of the Schedule trigger (PRD §7.1 T2, ADR 0024).

import Foundation

/// T2 Schedule: starts a Run on a cron, interval, daily or solar schedule (PRD §7.1 T2, ADR 0024; field kinds
/// from `mockups/shared/sample-flow.js` `ACTION_TYPES.schedule`).
///
/// Solar modes also need the location settings (ADR 0024); that check needs more than the config and is not
/// made here.
public struct ScheduleConfig: ActionConfig {
    /// How occurrences are computed (PRD §7.1 T2 `mode`).
    public enum Mode: String, CaseIterable, Sendable, Hashable {
        /// Five-field POSIX cron in `expression` (ADR 0024).
        case cron
        /// A fixed period in `expression`, Delay duration grammar, at least 5 s (ADR 0024).
        case interval
        /// `HH:mm` in `expression`, in the schedule's time zone (ADR 0024).
        case dailyAt = "daily_at"
        /// Local sunrise plus `offset_minutes`; `expression` is ignored.
        case sunrise
        /// Local sunset plus `offset_minutes`; `expression` is ignored.
        case sunset
    }

    /// A `days_of_week` entry: three-letter English day names, matched in any case (ADR 0024 `days_of_week`;
    /// the mockup writes `Mon`).
    public enum Weekday: String, CaseIterable, Sendable, Hashable {
        case mon, tue, wed, thu, fri, sat, sun
    }

    /// A `daily_at` time (ADR 0024).
    public struct TimeOfDay: Sendable, Hashable {
        /// 0–23.
        public var hour: Int
        /// 0–59.
        public var minute: Int
    }

    public static let actionType = ActionType.schedule

    /// The smallest `interval` accepted (ADR 0024).
    public static let minimumIntervalSeconds: Double = 5

    /// The schedule mode; `daily_at` when absent (mockup default).
    public var mode: Mode
    /// The expression as written; `nil` for solar modes and when absent.
    public var expression: String?
    /// The parsed `interval` period, set only in `interval` mode.
    public var interval: DurationLiteral?
    /// The parsed `daily_at` time, set only in `daily_at` mode.
    public var dailyAt: TimeOfDay?
    /// Minutes added to a solar event, negative for before; 0 when absent (PRD §7.1 T2).
    public var offsetMinutes: Int
    /// The IANA zone id; `nil` means the system zone (PRD §7.1 T2 "default system"), which `""` and `System`
    /// also select.
    public var timezone: String?
    /// The days occurrences may fall on, in the schedule's zone; empty means every day (ADR 0024).
    public var daysOfWeek: [Weekday]
    /// Whether the single most recent missed occurrence is replayed at launch or wake; false when absent
    /// (PRD §7.1 T2, ADR 0024).
    public var catchUp: Bool

    /// The zone occurrences are computed in (ADR 0024).
    public var timeZone: TimeZone {
        timezone.flatMap(TimeZone.init(identifier:)) ?? .current
    }

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    public static let declaredOutputShape: JSONValue = [
        "scheduled_for": ShapeLeaf.string,
        "fired_at": ShapeLeaf.string,
        "mode": ShapeLeaf.string,
    ]

    private init(reading reader: inout ConfigReader) {
        mode = reader.choice("mode", default: .dailyAt)
        expression = nil
        switch mode {
        case .cron:
            expression = reader.string("expression", required: true)
            if let expression {
                do {
                    _ = try CronExpression(parsing: expression)
                } catch {
                    reader.report("expression", error.message)
                }
            }
        case .interval:
            expression = reader.string("expression", required: true)
            interval = expression.flatMap { Self.interval($0, &reader) }
        case .dailyAt:
            expression = reader.string("expression", required: true)
            dailyAt = expression.flatMap { Self.timeOfDay($0, &reader) }
        case .sunrise, .sunset:
            break
        }
        offsetMinutes = reader.integer("offset_minutes") ?? 0
        if mode == .sunrise || mode == .sunset, abs(offsetMinutes) > ScheduleSpec.maximumOffsetMinutes {
            reader.report("offset_minutes", "must be between -1440 and 1440 minutes.")
        }
        timezone = Self.timezone(&reader)
        daysOfWeek = reader.choiceList("days_of_week", ignoringCase: true) ?? []
        catchUp = reader.bool("catch_up", default: false)
    }

    private static func interval(_ text: String, _ reader: inout ConfigReader) -> DurationLiteral? {
        do {
            let duration = try DurationLiteral(text)
            guard duration.seconds >= minimumIntervalSeconds else {
                reader.report("expression", "an interval must be at least 5 seconds.")
                return nil
            }
            guard duration.seconds <= ScheduleSpec.maximumInterval else {
                reader.report("expression", "an interval must be at most 366 days.")
                return nil
            }
            return duration
        } catch {
            reader.report("expression", error.message)
            return nil
        }
    }

    /// `HH:mm`, two digits each, 00:00 to 23:59 (ADR 0024).
    private static func timeOfDay(_ text: String, _ reader: inout ConfigReader) -> TimeOfDay? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in
            part.count == 2 && part.allSatisfy { $0.isASCII && $0.isNumber } ? Int(part) : nil
        }
        guard parts.count == 2, numbers.count == 2, numbers[0] < 24, numbers[1] < 60 else {
            reader.report("expression", "expected a 24-hour time HH:mm such as 07:30, got \(JSONValue.quote(text)).")
            return nil
        }
        return TimeOfDay(hour: numbers[0], minute: numbers[1])
    }

    /// An IANA zone id; `""` and `System` (any case, the inspector's default) read as the system zone. The
    /// reading is ``Foundation/TimeZone/sereno(parsing:)``, shared with the scheduler's `ScheduleSpec`.
    private static func timezone(_ reader: inout ConfigReader) -> String? {
        guard let text = reader.string("timezone"), !TimeZone.isSystemSpelling(text) else { return nil }
        guard TimeZone.sereno(parsing: text) != nil else {
            reader.report("timezone", "\(JSONValue.quote(text)) is not a known time zone identifier.")
            return nil
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension TimeZone {
    /// Whether `text` names the Mac's own zone: empty, blank or `System` in any case (the inspector's default).
    /// The one place this is decided; `ScheduleConfig` and `ScheduleSpec` both read time zones through it.
    static func isSystemSpelling(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty || trimmed == "system"
    }

    /// The zone `text` names: ``current`` for a system spelling, the IANA zone for a known id, `nil` otherwise.
    static func sereno(parsing text: String) -> TimeZone? {
        if isSystemSpelling(text) {
            return .current
        }
        return TimeZone(identifier: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
