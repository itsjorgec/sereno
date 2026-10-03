// ScheduleSummary — the readable line under the Schedule trigger's timing fields ("Weekdays at 07:00", "At sunset,
// 15 min after", "Every 5 minutes"; D-47, task 7b.4). Pure and UIKit-free: it reads the raw config, asks the engine's
// ScheduleConfig whether it is valid (ADR 0027 §5: one validator), and only describes what it can say exactly.

import FlowEngine
import Foundation

/// The summary of one Schedule config.
public enum ScheduleSummary: Sendable, Hashable {
    /// A sentence describing when the schedule fires.
    case text(String)
    /// The engine's message for the timing fields (an invalid cron, interval or time).
    case invalid(String)

    /// The line to show, either way.
    public var line: String {
        switch self {
        case let .text(text), let .invalid(text): text
        }
    }

    /// The summary of `config`, `nil` while the timing field is still empty.
    public static func make(_ config: [String: JSONValue]) -> ScheduleSummary? {
        let mode = config["mode"]?.stringValue.flatMap(ScheduleConfig.Mode.init(rawValue:)) ?? .dailyAt
        let expression = config["expression"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
        let timing: Set = ["mode", "expression", "offset_minutes"]
        let issue = ScheduleConfig.issues(in: config).first {
            timing.contains(InspectorFieldCoding.topLevelKey(of: $0.field))
        }
        if mode != .sunrise, mode != .sunset, expression.isEmpty {
            return nil
        }
        if let issue {
            return .invalid(InspectorFieldMessages.sentence(subject: subject(of: mode), message: issue.message))
        }
        let days = Weekdays(FieldValueCoding.strings(from: config["days_of_week"]))
        let base = switch mode {
        case .dailyAt: daily(expression, days: days)
        case .interval: interval(expression) + days.onlySuffix
        case .cron: cron(expression) + days.onlySuffix
        case .sunrise, .sunset: solar(mode, offset: config["offset_minutes"]?.intValue ?? 0) + days.onlySuffix
        }
        return .text(base + zoneSuffix(config))
    }

    /// The timing row's label in `mode` (the subject of an engine message).
    static func subject(of mode: ScheduleConfig.Mode) -> String {
        switch mode {
        case .cron: "Cron expression"
        case .interval: "Interval"
        case .dailyAt: "Time"
        case .sunrise, .sunset: "Offset"
        }
    }

    // MARK: - Modes

    /// "Every day at 07:30", "Weekdays at 07:30", "Mon, Wed at 07:30".
    static func daily(_ time: String, days: Weekdays) -> String {
        days.phrase + " at " + time
    }

    /// "Every 15 minutes", "Every hour", "Every 90 seconds".
    static func interval(_ text: String) -> String {
        guard let literal = try? DurationLiteral(text) else { return "Every " + text }
        return "Every " + every(seconds: literal.seconds)
    }

    /// "At sunset", "At sunset, 15 min after", "At sunrise, 10 min before".
    static func solar(_ mode: ScheduleConfig.Mode, offset: Int) -> String {
        let event = mode == .sunrise ? "sunrise" : "sunset"
        switch offset {
        case 0: return "At " + event
        case 1...: return "At \(event), \(offset) min after"
        default: return "At \(event), \(-offset) min before"
        }
    }

    // MARK: - Cron

    /// The common cron shapes in words; anything else reads "On a custom cron schedule".
    static func cron(_ expression: String) -> String {
        let fields = expression.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard fields.count == 5 else { return custom }
        let (minute, hour, dayOfMonth, month, dayOfWeek) = (fields[0], fields[1], fields[2], fields[3], fields[4])
        guard month == "*" else { return custom }
        if dayOfMonth == "*", dayOfWeek == "*" {
            if let text = cronTimes(minute: minute, hour: hour) {
                return text
            }
        }
        guard let minuteValue = Int(minute), let hourValue = Int(hour), (0 ... 59).contains(minuteValue),
              (0 ... 23).contains(hourValue) else { return custom }
        let time = String(format: "%02d:%02d", hourValue, minuteValue)
        return cronDays(dayOfMonth: dayOfMonth, dayOfWeek: dayOfWeek).map { $0 + " at " + time } ?? custom
    }

    /// "Every day", "Weekdays", "Monthly on day 1" for the day fields of a once-a-day cron; `nil` otherwise.
    private static func cronDays(dayOfMonth: String, dayOfWeek: String) -> String? {
        switch (dayOfMonth, dayOfWeek) {
        case ("*", "*"):
            "Every day"
        case let ("*", days):
            cronWeekdays(days)?.phrase
        case let (day, "*"):
            Int(day).flatMap { (1 ... 31).contains($0) ? "Monthly on day \($0)" : nil }
        default:
            nil
        }
    }

    static let custom = "On a custom cron schedule"

    /// Minute/hour patterns that repeat within a day: `* *`, `*/5 *`, `M *`, `M */N`.
    private static func cronTimes(minute: String, hour: String) -> String? {
        switch (minute, hour) {
        case ("*", "*"):
            return "Every minute"
        case let (step, "*") where step.hasPrefix("*/"):
            guard let count = Int(step.dropFirst(2)), count > 0 else { return nil }
            return count == 1 ? "Every minute" : "Every \(count) minutes"
        case let (value, "*"):
            guard let number = Int(value), (0 ... 59).contains(number) else { return nil }
            return number == 0 ? "Every hour, on the hour" : String(format: "Every hour at :%02d", number)
        case let (value, step) where step.hasPrefix("*/"):
            guard let number = Int(value), (0 ... 59).contains(number), let count = Int(step.dropFirst(2)),
                  count > 0 else { return nil }
            let every = count == 1 ? "Every hour" : "Every \(count) hours"
            return number == 0 ? every : every + String(format: " at :%02d", number)
        default:
            return nil
        }
    }

    /// A cron day-of-week field of numbers (0 or 7 = Sunday), ranges and lists, or `nil` for anything else.
    static func cronWeekdays(_ field: String) -> Weekdays? {
        var days = Set<Int>()
        for part in field.split(separator: ",") {
            let bounds = part.split(separator: "-").map { Int($0) }
            switch bounds.count {
            case 1:
                guard let day = bounds[0], (0 ... 7).contains(day) else { return nil }
                days.insert(day % 7)
            case 2:
                guard let low = bounds[0], let high = bounds[1], low <= high, (0 ... 7).contains(low),
                      (0 ... 7).contains(high) else { return nil }
                for day in low ... high {
                    days.insert(day % 7)
                }
            default:
                return nil
            }
        }
        // Cron counts from Sunday = 0; `Weekdays` from Monday = 0.
        return Weekdays(indices: Set(days.map { ($0 + 6) % 7 }))
    }

    // MARK: - Shared phrasing

    /// "minute", "15 minutes", "2 hours", "90 seconds" — the largest whole unit.
    static func every(seconds: Double) -> String {
        let units: [(Double, String)] = [(86400, "day"), (3600, "hour"), (60, "minute"), (1, "second")]
        for (size, name) in units where seconds >= size && seconds.truncatingRemainder(dividingBy: size) == 0 {
            let count = Int(seconds / size)
            return count == 1 ? name : "\(count) \(name)s"
        }
        return FieldValueCoding.numberText(seconds) + " seconds"
    }

    /// " (Europe/Madrid)" when a zone other than the system one is set.
    static func zoneSuffix(_ config: [String: JSONValue]) -> String {
        guard let zone = config["timezone"]?.stringValue?.trimmingCharacters(in: .whitespaces), !zone.isEmpty,
              zone.lowercased() != "system" else { return "" }
        return " (\(zone))"
    }

    /// A set of days of the week, Monday first.
    struct Weekdays: Hashable {
        static let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        /// 0 = Monday … 6 = Sunday.
        var indices: Set<Int>

        init(indices: Set<Int>) {
            self.indices = indices
        }

        /// `days_of_week` entries in any case; unknown names are ignored.
        init(_ names: [String]) {
            indices = Set(names.compactMap { name in
                Self.names.firstIndex { $0.caseInsensitiveCompare(name) == .orderedSame }
            })
        }

        /// Every day when empty or all seven.
        var isEveryDay: Bool {
            indices.isEmpty || indices.count == 7
        }

        /// "Every day", "Weekdays", "Weekends", "Mondays", "Mon, Wed, Fri".
        var phrase: String {
            if isEveryDay {
                return "Every day"
            }
            if indices == Set(0 ... 4) {
                return "Weekdays"
            }
            if indices == [5, 6] {
                return "Weekends"
            }
            let sorted = indices.sorted()
            if sorted.count == 1 {
                return ["Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays", "Sundays"][sorted[0]]
            }
            return sorted.map { Self.names[$0] }.joined(separator: ", ")
        }

        /// ", weekdays only" for a filter on a non-daily mode; empty for every day.
        var onlySuffix: String {
            guard !isEveryDay else { return "" }
            let text = phrase
            let shown = text == "Weekdays" || text == "Weekends" ? text.lowercased() : text
            return ", " + shown + " only"
        }
    }
}
