// ScheduleSpec — the Scheduler's own reading of a Schedule trigger's raw config (PRD §7.1 T2, ADR 0024).
//
// Task 3.1's `ScheduleConfig` is the typed config the inspector and `Flow.validate()` use; the scheduler keeps
// this internal reading so the two can land independently. `IntervalDuration` stands in for 3.1's shared
// `DurationLiteral` until the two are merged.

import Foundation

/// A validated schedule: when it fires, in which zone, on which days, and whether it catches up (ADR 0024).
struct ScheduleSpec: Sendable, Hashable {
    enum Mode: String, Sendable, CaseIterable {
        case cron
        case interval
        case dailyAt = "daily_at"
        case sunrise
        case sunset

        var isSolar: Bool {
            self == .sunrise || self == .sunset
        }
    }

    enum Rule: Sendable, Hashable {
        /// `cron`, and `daily_at` as the cron expression `mm HH * * *`.
        case cron(CronExpression)
        /// Seconds between fires, phase-locked to the enable time.
        case interval(TimeInterval)
        /// The solar event plus `offset_minutes`.
        case solar(SolarCalculator.Event, offsetMinutes: Int)
    }

    /// The shortest `interval` accepted (ADR 0024).
    static let minimumInterval: TimeInterval = 5
    /// The largest `offset_minutes` magnitude accepted: a day either side of the event.
    static let maximumOffsetMinutes = 1440

    let mode: Mode
    let rule: Rule
    let timeZone: TimeZone
    /// Allowed weekdays, 0 = Sunday; `nil` allows every day.
    let daysOfWeek: Set<Int>?
    let catchUp: Bool

    // MARK: - Parsing

    /// Reads `config`, collecting every problem as a ``ConfigIssue``; `hasLocation` says whether Settings ›
    /// General has coordinates, without which a solar schedule is invalid (ADR 0024).
    static func parse(_ config: [String: JSONValue], hasLocation: Bool) throws(ScheduleError) -> ScheduleSpec {
        var issues: [ConfigIssue] = []
        let mode = parseMode(config["mode"], issues: &issues)
        let rule = mode.flatMap { parseRule($0, config: config, hasLocation: hasLocation, issues: &issues) }
        let timeZone = parseTimeZone(config["timezone"], issues: &issues)
        let days = parseDays(config["days_of_week"], issues: &issues)
        var catchUp = false
        switch config["catch_up"] {
        case nil, .null: break
        case let .bool(value): catchUp = value
        default: issues.append(ConfigIssue(field: "catch_up", message: "catch_up must be true or false."))
        }
        guard issues.isEmpty, let mode, let rule else {
            throw ScheduleError(issues: issues)
        }
        return ScheduleSpec(mode: mode, rule: rule, timeZone: timeZone, daysOfWeek: days, catchUp: catchUp)
    }

    private static func parseMode(_ value: JSONValue?, issues: inout [ConfigIssue]) -> Mode? {
        if let text = value?.stringValue, let mode = Mode(rawValue: text) {
            return mode
        }
        let names = Mode.allCases.map(\.rawValue).joined(separator: ", ")
        issues.append(ConfigIssue(field: "mode", message: "mode must be one of \(names)."))
        return nil
    }

    private static func parseRule(
        _ mode: Mode,
        config: [String: JSONValue],
        hasLocation: Bool,
        issues: inout [ConfigIssue]
    ) -> Rule? {
        let expression = config["expression"]
        switch mode {
        case .cron:
            guard let text = expression?.stringValue else {
                issues.append(ConfigIssue(field: "expression", message: "expression needs a cron expression."))
                return nil
            }
            do throws(CronError) {
                return try .cron(CronExpression(parsing: text))
            } catch {
                issues.append(ConfigIssue(field: "expression", message: error.message))
                return nil
            }
        case .interval:
            return parseInterval(expression, issues: &issues)
        case .dailyAt:
            return parseDailyAt(expression, issues: &issues)
        case .sunrise, .sunset:
            return parseSolar(mode, offset: config["offset_minutes"], hasLocation: hasLocation, issues: &issues)
        }
    }

    private static func parseInterval(_ value: JSONValue?, issues: inout [ConfigIssue]) -> Rule? {
        guard let seconds = IntervalDuration.seconds(value) else {
            issues.append(ConfigIssue(
                field: "expression",
                message: "expression needs a duration like 30s, 5m, 2h, or a number of seconds."
            ))
            return nil
        }
        guard seconds >= minimumInterval else {
            issues.append(ConfigIssue(field: "expression", message: "The interval must be at least 5 seconds."))
            return nil
        }
        return .interval(seconds)
    }

    /// `HH:mm`, 24-hour, both parts two digits (ADR 0024), compiled to the cron expression `mm HH * * *`.
    private static func parseDailyAt(_ value: JSONValue?, issues: inout [ConfigIssue]) -> Rule? {
        let parts = value?.stringValue?.split(separator: ":", omittingEmptySubsequences: false) ?? []
        let numbers = parts.compactMap { part in
            part.count == 2 && part.allSatisfy { $0.isASCII && $0.isNumber } ? Int(part) : nil
        }
        guard parts.count == 2, numbers.count == 2, numbers[0] < 24, numbers[1] < 60,
              let cron = try? CronExpression(parsing: "\(numbers[1]) \(numbers[0]) * * *")
        else {
            issues.append(ConfigIssue(field: "expression", message: "expression needs a time as HH:mm, e.g. 07:30."))
            return nil
        }
        return .cron(cron)
    }

    private static func parseSolar(
        _ mode: Mode,
        offset: JSONValue?,
        hasLocation: Bool,
        issues: inout [ConfigIssue]
    ) -> Rule? {
        var minutes = 0
        switch offset {
        case nil, .null:
            break
        case let .number(value) where value == value.rounded() && abs(value) <= Double(maximumOffsetMinutes):
            minutes = Int(value)
        default:
            issues.append(ConfigIssue(
                field: "offset_minutes",
                message: "offset_minutes must be a whole number of minutes between -1440 and 1440."
            ))
            return nil
        }
        guard hasLocation else {
            issues.append(ConfigIssue(
                field: "mode",
                message: "Sunrise and sunset need a location; set it in Settings › General."
            ))
            return nil
        }
        return .solar(mode == .sunrise ? .sunrise : .sunset, offsetMinutes: minutes)
    }

    private static func parseTimeZone(_ value: JSONValue?, issues: inout [ConfigIssue]) -> TimeZone {
        switch value {
        case nil, .null:
            return .current
        case let .string(identifier):
            if let zone = TimeZone(identifier: identifier) {
                return zone
            }
        default:
            break
        }
        issues.append(ConfigIssue(field: "timezone", message: "timezone must be an IANA zone like America/Chicago."))
        return .current
    }

    /// Day names (`Mon`, `monday`, any case) or numbers 0–7 (0 and 7 are Sunday); an empty list means every day.
    private static func parseDays(_ value: JSONValue?, issues: inout [ConfigIssue]) -> Set<Int>? {
        guard let value, !value.isNull else { return nil }
        guard let items = value.arrayValue else {
            issues.append(ConfigIssue(field: "days_of_week", message: "days_of_week must be a list of days."))
            return nil
        }
        var days = Set<Int>()
        for (index, item) in items.enumerated() {
            guard let day = weekday(item) else {
                issues.append(ConfigIssue(
                    field: "days_of_week[\(index)]",
                    message: "Days are names like Mon or numbers 0–7 (0 and 7 are Sunday)."
                ))
                continue
            }
            days.insert(day)
        }
        return days.isEmpty ? nil : days
    }

    private static func weekday(_ item: JSONValue) -> Int? {
        switch item {
        case let .number(value) where value == value.rounded() && value >= 0 && value <= 7:
            return Int(value) % 7
        case let .string(text):
            let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            let lower = text.lowercased()
            let full = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            return names.firstIndex(of: lower) ?? full.firstIndex(of: lower)
        default:
            return nil
        }
    }
}

/// The Delay duration grammar (PRD §7.2 A5): `30s`, `5m`, `2h`, or a whole number of seconds as a string or
/// a JSON number. Placeholder for task 3.1's shared `DurationLiteral`.
enum IntervalDuration {
    static func seconds(_ value: JSONValue?) -> TimeInterval? {
        switch value {
        case let .number(number) where number.isFinite && number >= 0:
            number
        case let .string(text):
            seconds(text)
        default:
            nil
        }
    }

    static func seconds(_ text: String) -> TimeInterval? {
        var digits = Substring(text)
        var multiplier: TimeInterval = 1
        switch text.last {
        case "s": digits = digits.dropLast()
        case "m": digits = digits.dropLast()
            multiplier = 60
        case "h": digits = digits.dropLast()
            multiplier = 3600
        default: break
        }
        guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let count = Int(digits)
        else { return nil }
        return TimeInterval(count) * multiplier
    }
}
