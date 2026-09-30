// CivilTime — wall-clock minutes in a time zone and their mapping to instants (ADR 0024 "Time zone").
//
// Schedules are computed in civil time and each civil minute is then mapped to an instant, so DST is handled
// in one place: a minute inside a skipped hour maps to the transition instant (the next valid instant), and a
// minute inside a repeated hour maps to its earlier instant (it fires once). Pure arithmetic over the
// proleptic Gregorian calendar plus `TimeZone.secondsFromGMT(for:)`; no `Calendar` state to share.

import Foundation

/// A civil (wall-clock) minute: year, month 1–12, day 1–31, hour 0–23, minute 0–59 (ADR 0024).
struct CivilDateTime: Sendable, Hashable {
    var year: Int
    var month: Int
    var day: Int
    var hour: Int
    var minute: Int

    init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0) {
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
    }

    /// The civil minute `date` falls in, in `timeZone` (seconds are truncated).
    init(_ date: Date, in timeZone: TimeZone) {
        let offset = timeZone.secondsFromGMT(for: date)
        let local = Int(date.timeIntervalSince1970.rounded(.down)) + offset
        let days = Self.floorDivide(local, 86400)
        let seconds = local - days * 86400
        self = Self.midnight(ofDay: days)
        hour = seconds / 3600
        minute = seconds % 3600 / 60
    }

    // MARK: - Calendar arithmetic

    /// Day of the week, 0 = Sunday … 6 = Saturday (the cron numbering, ADR 0024).
    var weekday: Int {
        // Days since 1970-01-01, a Thursday (4).
        let days = Self.days(fromCivil: year, month, day)
        return (days % 7 + 7 + 4) % 7
    }

    /// Days since 1970-01-01 of this minute's date.
    var dayNumber: Int {
        Self.days(fromCivil: year, month, day)
    }

    /// The minute read as if the zone were UTC: seconds since 1970-01-01T00:00 local.
    var localSeconds: Int {
        dayNumber * 86400 + hour * 3600 + minute * 60
    }

    static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2: isLeapYear(year) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// Days since 1970-01-01 of a proleptic Gregorian date (H. Hinnant's `days_from_civil`).
    static func days(fromCivil year: Int, _ month: Int, _ day: Int) -> Int {
        let shifted = month <= 2 ? year - 1 : year
        let era = floorDivide(shifted, 400)
        let yearOfEra = shifted - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// Midnight of the proleptic Gregorian date `days` after 1970-01-01 (H. Hinnant's `civil_from_days`).
    static func midnight(ofDay days: Int) -> CivilDateTime {
        let shifted = days + 719_468
        let era = floorDivide(shifted, 146_097)
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return CivilDateTime(year: year, month: month, day: day)
    }

    static func floorDivide(_ lhs: Int, _ rhs: Int) -> Int {
        let quotient = lhs / rhs
        return lhs % rhs < 0 ? quotient - 1 : quotient
    }

    // MARK: - Stepping (each resets the finer fields, carrying into the coarser ones)

    mutating func advanceMonth() {
        month += 1
        if month > 12 {
            month = 1
            year += 1
        }
        day = 1
        hour = 0
        minute = 0
    }

    mutating func advanceDay() {
        day += 1
        if day > Self.daysInMonth(year: year, month: month) {
            advanceMonth()
            return
        }
        hour = 0
        minute = 0
    }

    mutating func advanceHour() {
        hour += 1
        if hour > 23 {
            advanceDay()
            return
        }
        minute = 0
    }

    mutating func advanceMinute() {
        minute += 1
        if minute > 59 {
            advanceHour()
        }
    }

    // MARK: - Civil → instant

    /// The instant this civil minute denotes in `timeZone` (ADR 0024 "Time zone"): the earlier instant when the
    /// minute occurs twice (a repeated hour fires once), the transition instant when it does not occur at all
    /// (a skipped hour fires at the next valid instant).
    func instant(in timeZone: TimeZone) -> Date {
        let local = Double(localSeconds)
        // The offsets in force a day either side bracket any transition near this minute.
        let offsetBefore = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: local - 86400))
        let offsetAfter = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: local + 86400))
        let valid = [offsetBefore, offsetAfter]
            .map { Date(timeIntervalSince1970: local - Double($0)) }
            .filter { Double(timeZone.secondsFromGMT(for: $0)) == local - $0.timeIntervalSince1970 }
        if let earliest = valid.min() {
            return earliest
        }
        // A gap: the wall clock jumps over this minute; the first valid instant is the transition itself.
        let beforeGap = Date(timeIntervalSince1970: local - Double(offsetAfter))
        return timeZone.nextDaylightSavingTimeTransition(after: beforeGap)
            ?? Date(timeIntervalSince1970: local - Double(offsetBefore))
    }

    /// The first instant of the civil day after this one, in `timeZone`.
    func startOfNextDay(in timeZone: TimeZone) -> Date {
        var next = CivilDateTime(year: year, month: month, day: day)
        next.advanceDay()
        return next.instant(in: timeZone)
    }
}
