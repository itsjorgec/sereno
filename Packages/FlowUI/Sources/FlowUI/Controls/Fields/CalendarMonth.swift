// CalendarMonth — the pure model of the app's date-time picker (D-121, `CalendarPopover`, `DateTimeField`): the six
// weeks a month shows in the locale's first-weekday order, the weekday row, the header title, stepping a date by a
// day, a week or a month (or to the first or last day of its month) while keeping its time of day, clamping to an
// optional range, which days a range allows, and the time row's arithmetic (`CalendarTime`). The calendar, locale
// and time zone are injected (`CalendarMonth.calendar(locale:timeZone:)`), so tests pin them; the views pass the
// Mac's. UIKit-free, no state.

import Foundation

struct CalendarMonth: Equatable, Sendable {
    /// One cell of the grid: the day's first instant, its number, and whether it belongs to the month shown.
    struct Day: Hashable, Sendable, Identifiable {
        let start: Date
        let number: Int
        let isInMonth: Bool

        var id: Date {
            start
        }
    }

    /// The grid always has six rows, so the popover keeps its height from month to month.
    static let weekCount = 6
    static let daysPerWeek = 7

    let calendar: Calendar
    /// The first instant of the month's 1st.
    let start: Date

    init(containing date: Date, calendar: Calendar) {
        self.calendar = calendar
        let parts = calendar.dateComponents([.year, .month], from: date)
        start = calendar.date(from: parts).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
    }

    /// A Gregorian calendar (the Mac's own identifier) with `locale` and `timeZone` set; its first weekday is the
    /// locale's.
    static func calendar(
        identifier: Calendar.Identifier = .gregorian, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.locale = locale
        calendar.timeZone = timeZone
        return calendar
    }

    // MARK: Header and weekday row

    /// "November 2026" in the calendar's locale.
    var title: String {
        var style = Date.FormatStyle(
            locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone
        )
        style = style.month(.wide).year()
        return start.formatted(style)
    }

    /// Two-letter weekday names from the locale's first weekday ("Su" … "Sa" in the US, "Mo" … "So" in Germany).
    var weekdaySymbols: [String] {
        Self.rotated(calendar.shortStandaloneWeekdaySymbols, firstWeekday: calendar.firstWeekday)
            .map { String($0.prefix(2)) }
    }

    /// Full weekday names in the same order, for VoiceOver.
    var weekdayNames: [String] {
        Self.rotated(calendar.standaloneWeekdaySymbols, firstWeekday: calendar.firstWeekday)
    }

    private static func rotated(_ symbols: [String], firstWeekday: Int) -> [String] {
        let first = max(0, min(symbols.count - 1, firstWeekday - 1))
        return Array(symbols[first...] + symbols[..<first])
    }

    // MARK: Grid

    /// How many cells of the previous month come before the 1st.
    var leadingDays: Int {
        let weekday = calendar.component(.weekday, from: start)
        return (weekday - calendar.firstWeekday + Self.daysPerWeek) % Self.daysPerWeek
    }

    /// The 42 cells, row by row. Each is a day's first instant, so a zone that skips midnight still gets one cell a
    /// day.
    var days: [Day] {
        let month = calendar.component(.month, from: start)
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: start) ?? start
        return (0 ..< Self.weekCount * Self.daysPerWeek).map { index in
            // Counted from noon, which every day has, then taken back to the day's start.
            let offset = index - leadingDays
            let day = calendar.date(byAdding: .day, value: offset, to: noon) ?? noon
            return Day(
                start: calendar.startOfDay(for: day),
                number: calendar.component(.day, from: day),
                isInMonth: calendar.component(.month, from: day) == month
            )
        }
    }

    /// `days` in rows of seven.
    var weeks: [[Day]] {
        let all = days
        return (0 ..< Self.weekCount).map { row in
            Array(all[row * Self.daysPerWeek ..< (row + 1) * Self.daysPerWeek])
        }
    }

    func adding(months: Int) -> CalendarMonth {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: start) ?? start
        let moved = calendar.date(byAdding: .month, value: months, to: noon) ?? noon
        return CalendarMonth(containing: moved, calendar: calendar)
    }

    func contains(_ date: Date) -> Bool {
        calendar.isDate(date, equalTo: start, toGranularity: .month)
    }

    // MARK: Days

    /// The cell for the day `date` falls on (in this month or not).
    func day(containing date: Date) -> Day {
        Day(
            start: calendar.startOfDay(for: date),
            number: calendar.component(.day, from: date),
            isInMonth: contains(date)
        )
    }

    func isToday(_ day: Day, now: Date) -> Bool {
        calendar.isDate(day.start, inSameDayAs: now)
    }

    func isSelected(_ day: Day, selection: Date) -> Bool {
        calendar.isDate(day.start, inSameDayAs: selection)
    }

    /// Whether any instant of `day` lies in `range` (every day when there is none).
    func allows(_ day: Day, in range: ClosedRange<Date>?) -> Bool {
        guard let range else { return true }
        let end = calendar.date(byAdding: .day, value: 1, to: day.start) ?? day.start
        return day.start <= range.upperBound && end > range.lowerBound
    }

    /// "Friday, November 6, 2026": a cell's VoiceOver label.
    func accessibilityLabel(for day: Day) -> String {
        var style = Date.FormatStyle(
            date: .complete, time: .omitted, locale: calendar.locale ?? .current, calendar: calendar
        )
        style.timeZone = calendar.timeZone
        return day.start.formatted(style)
    }

    // MARK: Stepping

    /// How the keyboard moves the selection in the grid.
    enum Step: Equatable, Sendable {
        case day(Int)
        case week(Int)
        case month(Int)
        case firstOfMonth
        case lastOfMonth
    }

    /// `date` moved by `step` at the same wall-clock time (across a DST change too), then clamped to `range`. A
    /// month step that lands past the month's end takes its last day (Jan 31 → Feb 28).
    static func step(
        _ date: Date, by step: Step, calendar: Calendar, range: ClosedRange<Date>? = nil
    ) -> Date {
        let moved: Date? = switch step {
        case let .day(count): calendar.date(byAdding: .day, value: count, to: date)
        case let .week(count): calendar.date(byAdding: .day, value: 7 * count, to: date)
        case let .month(count): calendar.date(byAdding: .month, value: count, to: date)
        case .firstOfMonth: dayOfMonth(date, last: false, calendar: calendar)
        case .lastOfMonth: dayOfMonth(date, last: true, calendar: calendar)
        }
        return clamp(moved ?? date, to: range)
    }

    private static func dayOfMonth(_ date: Date, last: Bool, calendar: Calendar) -> Date? {
        guard let days = calendar.range(of: .day, in: .month, for: date) else { return nil }
        let current = calendar.component(.day, from: date)
        let target = last ? days.upperBound - 1 : days.lowerBound
        return calendar.date(byAdding: .day, value: target - current, to: date)
    }

    /// `day`'s date at `time`'s hour and minute (seconds dropped); in a DST gap, the next valid time.
    static func combining(day: Date, timeOf time: Date, calendar: Calendar) -> Date {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(
            bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day,
            matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward
        ) ?? day
    }

    static func clamp(_ date: Date, to range: ClosedRange<Date>?) -> Date {
        guard let range else { return date }
        return min(max(date, range.lowerBound), range.upperBound)
    }
}

// MARK: - Time row

/// The popover's hour and minute fields and AM/PM control: what they show, how ↑ ↓ step them and how typed text is
/// read. Steps wrap within the day (hours) or the hour (minutes) and never change the date.
enum CalendarTime {
    /// Minutes step by 1, ⇧ by 5.
    static let minuteStep = 1
    static let shiftedMinuteStep = 5

    /// Whether `locale` writes times with AM/PM ("h a" in the US, "HH" in the UK).
    static func uses12Hour(_ locale: Locale) -> Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? ""
        // Quoted literals ("HH 'Uhr'") are text, not fields.
        let fields = format.split(separator: "'", omittingEmptySubsequences: false).enumerated()
            .filter { $0.offset.isMultiple(of: 2) }.map(\.element).joined()
        return fields.contains { "ahKb".contains($0) }
    }

    static func hour(of date: Date, calendar: Calendar) -> Int {
        calendar.component(.hour, from: date)
    }

    static func minute(of date: Date, calendar: Calendar) -> Int {
        calendar.component(.minute, from: date)
    }

    static func isPM(_ date: Date, calendar: Calendar) -> Bool {
        hour(of: date, calendar: calendar) >= 12
    }

    /// The hour field's two digits: "01" … "12" with AM/PM, else "00" … "23".
    static func hourText(_ date: Date, calendar: Calendar, twelveHour: Bool) -> String {
        let hour = hour(of: date, calendar: calendar)
        let shown = twelveHour ? (hour % 12 == 0 ? 12 : hour % 12) : hour
        return twoDigits(shown)
    }

    static func minuteText(_ date: Date, calendar: Calendar) -> String {
        twoDigits(minute(of: date, calendar: calendar))
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    /// `date` at `hour` (0 … 23) and `minute`, same day.
    static func setting(hour: Int, minute: Int, of date: Date, calendar: Calendar) -> Date {
        calendar.date(
            bySettingHour: hour, minute: minute, second: 0, of: date,
            matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward
        ) ?? date
    }

    static func steppingHour(_ date: Date, by delta: Int, calendar: Calendar) -> Date {
        let hour = (hour(of: date, calendar: calendar) + delta % 24 + 24) % 24
        return setting(hour: hour, minute: minute(of: date, calendar: calendar), of: date, calendar: calendar)
    }

    static func steppingMinute(_ date: Date, by delta: Int, calendar: Calendar) -> Date {
        let minute = (minute(of: date, calendar: calendar) + delta % 60 + 60) % 60
        return setting(hour: hour(of: date, calendar: calendar), minute: minute, of: date, calendar: calendar)
    }

    /// AM ↔ PM at the same clock reading.
    static func settingPM(_ isPM: Bool, of date: Date, calendar: Calendar) -> Date {
        let hour = hour(of: date, calendar: calendar)
        guard (hour >= 12) != isPM else { return date }
        return setting(
            hour: isPM ? hour + 12 : hour - 12, minute: minute(of: date, calendar: calendar), of: date,
            calendar: calendar
        )
    }

    /// The 0 … 23 hour typed in the hour field, or nil for text that is not an hour: 1 … 12 with AM/PM (keeping
    /// `isPM`), 0 … 23 without.
    static func typedHour(_ text: String, isPM: Bool, twelveHour: Bool) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else { return nil }
        if twelveHour {
            guard (1 ... 12).contains(value) else { return nil }
            return value % 12 + (isPM ? 12 : 0)
        }
        return (0 ... 23).contains(value) ? value : nil
    }

    static func typedMinute(_ text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (0 ... 59).contains(value) else {
            return nil
        }
        return value
    }

    /// "CST", or the zone's identifier when it has no abbreviation.
    static func zoneAbbreviation(_ date: Date, calendar: Calendar) -> String {
        calendar.timeZone.abbreviation(for: date) ?? calendar.timeZone.identifier
    }
}
