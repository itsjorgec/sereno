// CronExpression — the five-field Vixie cron dialect of the Schedule trigger (PRD §7.1 T2, ADR 0024 "Cron").

import Foundation

/// A parsed five-field cron expression, `minute hour day-of-month month day-of-week` (ADR 0024).
///
/// Supported: `*`, lists `1,15`, ranges `1-5`, steps `*/15` and `1-30/5`, three-letter month and day names
/// (`jan`, `mon`, case-insensitive, also inside ranges), and `0` or `7` for Sunday. When day of month and day of
/// week are both restricted a day matches either one (Vixie OR); when either starts with `*` both must match.
/// Not supported: a seconds field, `L`, `W`, `#`, `?`, and `@` macros.
public struct CronExpression: Sendable, Hashable {
    let minutes: CronField
    let hours: CronField
    let daysOfMonth: CronField
    let months: CronField
    let daysOfWeek: CronField

    /// Parses `text`, throwing a ``CronError`` whose message names the offending field (ADR 0024).
    public init(parsing text: String) throws(CronError) {
        if text.first == "@" {
            throw CronError(code: .unsupported, message: "Cron macros like \"\(text)\" are not supported.")
        }
        let fields = text.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard fields.count == 5 else {
            throw CronError(
                code: .fieldCount,
                message: "A cron expression has 5 fields (minute hour day-of-month month day-of-week); "
                    + "found \(fields.count)."
            )
        }
        minutes = try CronField.parse(fields[0], kind: .minute)
        hours = try CronField.parse(fields[1], kind: .hour)
        daysOfMonth = try CronField.parse(fields[2], kind: .dayOfMonth)
        months = try CronField.parse(fields[3], kind: .month)
        daysOfWeek = try CronField.parse(fields[4], kind: .dayOfWeek)
    }

    /// Whether the civil date matches the day fields under the Vixie AND/OR rule (ADR 0024).
    func matchesDay(_ civil: CivilDateTime) -> Bool {
        let dayOfMonth = daysOfMonth.contains(civil.day)
        let dayOfWeek = daysOfWeek.contains(civil.weekday)
        if daysOfMonth.isWildcard || daysOfWeek.isWildcard {
            return dayOfMonth && dayOfWeek
        }
        return dayOfMonth || dayOfWeek
    }

    /// The first instant strictly after `date` whose civil minute in `timeZone` matches, or `nil` when none
    /// falls within five years of `date` (`0 0 30 2 *`).
    ///
    /// The search walks civil time and maps each match to an instant (ADR 0024 "Time zone"): a match inside a
    /// skipped hour fires at the transition, one inside a repeated hour fires once, at its first instant.
    public func nextOccurrence(after date: Date, in timeZone: TimeZone) -> Date? {
        var civil = CivilDateTime(date, in: timeZone)
        let limit = civil.dayNumber + 5 * 366
        civil.advanceMinute()
        while civil.dayNumber <= limit {
            if !months.contains(civil.month) {
                civil.advanceMonth()
            } else if !matchesDay(civil) {
                civil.advanceDay()
            } else if !hours.contains(civil.hour) {
                civil.advanceHour()
            } else if !minutes.contains(civil.minute) {
                civil.advanceMinute()
            } else {
                let instant = civil.instant(in: timeZone)
                if instant > date {
                    return instant
                }
                // The second pass of a repeated hour: its minutes already fired on the first pass.
                civil.advanceMinute()
            }
        }
        return nil
    }
}
