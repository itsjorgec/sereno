// CalendarMonthTests — the date-time picker's pure model (D-121): the six weeks of a month in the locale's
// first-weekday
// order, the weekday row and title, stepping by day, week and month (keeping the time, across DST changes, month ends
// and leap years), Home / End, clamping and which days a range allows, the time row's arithmetic in a 12- and a
// 24-hour locale, and the grid's keys. Every calendar, locale and zone is pinned.

@testable import FlowUI
import Foundation
import SwiftUI
import Testing

@Suite("CalendarMonth")
struct CalendarMonthTests {
    static let us = Locale(identifier: "en_US")
    static let germany = Locale(identifier: "de_DE")
    static let britain = Locale(identifier: "en_GB")
    static let newYork = TimeZone(identifier: "America/New_York") ?? .gmt
    static let saoPaulo = TimeZone(identifier: "America/Sao_Paulo") ?? .gmt

    static func calendar(_ locale: Locale = us, _ zone: TimeZone = newYork) -> Calendar {
        CalendarMonth.calendar(locale: locale, timeZone: zone)
    }

    static func date(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
        in calendar: Calendar = calendar()
    ) throws -> Date {
        try #require(calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute
        )))
    }

    static func parts(_ date: Date, _ calendar: Calendar = calendar()) -> [Int] {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return [parts.year, parts.month, parts.day, parts.hour, parts.minute].map { $0 ?? -1 }
    }

    // MARK: Grid

    @Test("November 2026 in the US: Sunday first, the 1st in the first cell, six weeks across the DST change")
    func usNovember() throws {
        let month = try CalendarMonth(containing: Self.date(2026, 11, 18, 9), calendar: Self.calendar())
        #expect(month.title == "November 2026")
        #expect(month.weekdaySymbols == ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"])
        #expect(month.leadingDays == 0)
        let days = month.days
        #expect(days.count == 42)
        #expect(month.weeks.count == 6)
        #expect(month.weeks.allSatisfy { $0.count == 7 })
        #expect(Set(days.map(\.start)).count == 42)
        #expect(days.prefix(30).map(\.number) == Array(1 ... 30))
        let firstThirtyInMonth = days.prefix(30).allSatisfy(\.isInMonth)
        #expect(firstThirtyInMonth)
        #expect(days.suffix(12).map(\.number) == Array(1 ... 12))
        #expect(!days.suffix(12).contains { $0.isInMonth })
        // Nov 1 is the day the clocks go back; each cell is still its day's midnight.
        #expect(days.allSatisfy { Self.parts($0.start)[3] == 0 })
    }

    @Test("a Monday-first locale puts Sunday last and the 1st after six leading days")
    func mondayFirst() throws {
        let calendar = Self.calendar(Self.germany)
        let month = try CalendarMonth(containing: Self.date(2026, 11, 1, in: calendar), calendar: calendar)
        #expect(month.weekdaySymbols.first == "Mo")
        #expect(month.weekdaySymbols.last == "So")
        #expect(month.leadingDays == 6)
        #expect(month.days[6].number == 1)
        #expect(month.days[5].number == 31)
        #expect(!month.days[5].isInMonth)
    }

    @Test("March 2026 in New York: the spring-forward day is one cell, every cell its own day")
    func springForward() throws {
        let month = try CalendarMonth(containing: Self.date(2026, 3, 8, 12), calendar: Self.calendar())
        let inMonth = month.days.filter(\.isInMonth)
        #expect(inMonth.map(\.number) == Array(1 ... 31))
        #expect(Set(month.days.map(\.start)).count == 42)
    }

    @Test("a zone that skipped midnight (São Paulo, Nov 4 2018) still gets one cell a day")
    func skippedMidnight() throws {
        let calendar = Self.calendar(Self.us, Self.saoPaulo)
        let month = try CalendarMonth(containing: Self.date(2018, 11, 20, 12, in: calendar), calendar: calendar)
        let inMonth = month.days.filter(\.isInMonth)
        #expect(inMonth.map(\.number) == Array(1 ... 30))
        #expect(Set(month.days.map(\.start)).count == 42)
        let fourth = try #require(inMonth.first { $0.number == 4 })
        #expect(Self.parts(fourth.start, calendar)[3] == 1)
    }

    @Test("leap years: February 2028 has 29 days, February 2026 has 28")
    func leapYears() throws {
        let leap = try CalendarMonth(containing: Self.date(2028, 2, 10), calendar: Self.calendar())
        #expect(leap.days.filter(\.isInMonth).count == 29)
        let plain = try CalendarMonth(containing: Self.date(2026, 2, 10), calendar: Self.calendar())
        #expect(plain.days.filter(\.isInMonth).count == 28)
        #expect(plain.adding(months: 1).title == "March 2026")
        #expect(plain.adding(months: -2).title == "December 2025")
    }

    @Test("today, the selected day, contains and a cell's VoiceOver label")
    func dayFacts() throws {
        let month = try CalendarMonth(containing: Self.date(2026, 11, 6, 23, 27), calendar: Self.calendar())
        let sixth = try #require(month.days.first { $0.number == 6 && $0.isInMonth })
        #expect(month.accessibilityLabel(for: sixth) == "Friday, November 6, 2026")
        #expect(try month.isToday(sixth, now: Self.date(2026, 11, 6, 8)))
        #expect(try !month.isToday(sixth, now: Self.date(2026, 11, 7, 8)))
        #expect(try month.isSelected(sixth, selection: Self.date(2026, 11, 6, 23, 59)))
        #expect(try month.contains(Self.date(2026, 11, 30, 23, 59)))
        #expect(try !month.contains(Self.date(2026, 12, 1)))
        #expect(try month.day(containing: Self.date(2026, 12, 1, 9)).isInMonth == false)
    }

    // MARK: Stepping

    @Test("a day step keeps the wall-clock time across the spring-forward change")
    func dayStepAcrossDST() throws {
        let calendar = Self.calendar()
        let start = try Self.date(2026, 3, 7, 10, 30)
        let next = CalendarMonth.step(start, by: .day(1), calendar: calendar)
        #expect(Self.parts(next) == [2026, 3, 8, 10, 30])
        #expect(next.timeIntervalSince(start) == 23 * 3600)
        let back = CalendarMonth.step(next, by: .day(-1), calendar: calendar)
        #expect(back == start)
    }

    @Test("a week step keeps the time across the fall-back change")
    func weekStepAcrossDST() throws {
        let start = try Self.date(2026, 10, 28, 9, 15)
        let next = CalendarMonth.step(start, by: .week(1), calendar: Self.calendar())
        #expect(Self.parts(next) == [2026, 11, 4, 9, 15])
        #expect(next.timeIntervalSince(start) == 7 * 86400 + 3600)
    }

    @Test("a month step takes the last day when the day is past the month's end, leap years included")
    func monthEnds() throws {
        let calendar = Self.calendar()
        #expect(try Self.parts(CalendarMonth.step(Self.date(2026, 1, 31, 8), by: .month(1), calendar: calendar))
            == [2026, 2, 28, 8, 0])
        #expect(try Self.parts(CalendarMonth.step(Self.date(2028, 1, 31, 8), by: .month(1), calendar: calendar))
            == [2028, 2, 29, 8, 0])
        #expect(try Self.parts(CalendarMonth.step(Self.date(2026, 3, 31, 8), by: .month(-1), calendar: calendar))
            == [2026, 2, 28, 8, 0])
        #expect(try Self.parts(CalendarMonth.step(Self.date(2026, 12, 15, 8), by: .month(1), calendar: calendar))
            == [2027, 1, 15, 8, 0])
    }

    @Test("Home and End go to the month's first and last day at the same time")
    func homeEnd() throws {
        let calendar = Self.calendar()
        let date = try Self.date(2028, 2, 12, 17, 5)
        #expect(Self.parts(CalendarMonth.step(date, by: .firstOfMonth, calendar: calendar)) == [2028, 2, 1, 17, 5])
        #expect(Self.parts(CalendarMonth.step(date, by: .lastOfMonth, calendar: calendar)) == [2028, 2, 29, 17, 5])
    }

    @Test("a step and a pick are clamped into the range; days outside it are not allowed")
    func clampedToRange() throws {
        let calendar = Self.calendar()
        let range = try Self.date(2026, 11, 5, 12) ... Self.date(2026, 11, 20, 12)
        let late = try CalendarMonth.step(Self.date(2026, 11, 19, 15), by: .week(1), calendar: calendar, range: range)
        #expect(late == range.upperBound)
        let early = try CalendarMonth.step(Self.date(2026, 11, 6, 9), by: .day(-3), calendar: calendar, range: range)
        #expect(early == range.lowerBound)
        #expect(CalendarMonth.clamp(range.lowerBound, to: nil) == range.lowerBound)
        let month = CalendarMonth(containing: range.lowerBound, calendar: calendar)
        let allowed = month.days.filter { month.allows($0, in: range) }.map(\.number)
        #expect(allowed == Array(5 ... 20))
        #expect(month.days.allSatisfy { month.allows($0, in: nil) })
    }

    @Test("combining a day with a time keeps the time; in the spring-forward gap it takes the next valid time")
    func combining() throws {
        let calendar = Self.calendar()
        let kept = try CalendarMonth.combining(
            day: Self.date(2026, 11, 6), timeOf: Self.date(2025, 1, 1, 23, 27), calendar: calendar
        )
        #expect(Self.parts(kept) == [2026, 11, 6, 23, 27])
        let gap = try CalendarMonth.combining(
            day: Self.date(2026, 3, 8), timeOf: Self.date(2026, 3, 1, 2, 30), calendar: calendar
        )
        #expect(Self.parts(gap)[2] == 8)
        #expect(Self.parts(gap)[3] == 3)
    }

    // MARK: Keys

    @Test("the grid's keys: arrows, option-arrows, Home and End")
    func keys() {
        #expect(CalendarPopover.step(for: .leftArrow, modifiers: []) == .day(-1))
        #expect(CalendarPopover.step(for: .rightArrow, modifiers: []) == .day(1))
        #expect(CalendarPopover.step(for: .upArrow, modifiers: []) == .week(-1))
        #expect(CalendarPopover.step(for: .downArrow, modifiers: []) == .week(1))
        #expect(CalendarPopover.step(for: .leftArrow, modifiers: .option) == .month(-1))
        #expect(CalendarPopover.step(for: .rightArrow, modifiers: .option) == .month(1))
        #expect(CalendarPopover.step(for: .home, modifiers: []) == .firstOfMonth)
        #expect(CalendarPopover.step(for: .end, modifiers: []) == .lastOfMonth)
        #expect(CalendarPopover.step(for: "a", modifiers: []) == nil)
    }

    // MARK: Time row

    @Test("a 12-hour locale shows 1–12 with AM/PM; a 24-hour locale 00–23 without")
    func hourClock() throws {
        #expect(CalendarTime.uses12Hour(Self.us))
        #expect(!CalendarTime.uses12Hour(Self.britain))
        #expect(!CalendarTime.uses12Hour(Self.germany))
        let calendar = Self.calendar()
        let late = try Self.date(2026, 11, 6, 23, 7)
        let midnight = try Self.date(2026, 11, 6, 0, 0)
        #expect(CalendarTime.hourText(late, calendar: calendar, twelveHour: true) == "11")
        #expect(CalendarTime.hourText(midnight, calendar: calendar, twelveHour: true) == "12")
        #expect(CalendarTime.hourText(late, calendar: calendar, twelveHour: false) == "23")
        #expect(CalendarTime.hourText(midnight, calendar: calendar, twelveHour: false) == "00")
        #expect(CalendarTime.minuteText(late, calendar: calendar) == "07")
        #expect(CalendarTime.isPM(late, calendar: calendar))
        #expect(!CalendarTime.isPM(midnight, calendar: calendar))
    }

    @Test("typed hours and minutes: valid ones read, anything else is refused")
    func typed() {
        #expect(CalendarTime.typedHour("12", isPM: false, twelveHour: true) == 0)
        #expect(CalendarTime.typedHour("12", isPM: true, twelveHour: true) == 12)
        #expect(CalendarTime.typedHour("3", isPM: true, twelveHour: true) == 15)
        #expect(CalendarTime.typedHour("13", isPM: false, twelveHour: true) == nil)
        #expect(CalendarTime.typedHour("0", isPM: false, twelveHour: true) == nil)
        #expect(CalendarTime.typedHour("23", isPM: false, twelveHour: false) == 23)
        #expect(CalendarTime.typedHour("24", isPM: false, twelveHour: false) == nil)
        #expect(CalendarTime.typedHour("", isPM: false, twelveHour: false) == nil)
        #expect(CalendarTime.typedMinute("59") == 59)
        #expect(CalendarTime.typedMinute("60") == nil)
        #expect(CalendarTime.typedMinute("x") == nil)
    }

    @Test("steps wrap within the day or the hour and never change the date; AM/PM flips at the same reading")
    func timeSteps() throws {
        let calendar = Self.calendar()
        let date = try Self.date(2026, 11, 6, 23, 58)
        #expect(Self.parts(CalendarTime.steppingHour(date, by: 1, calendar: calendar)) == [2026, 11, 6, 0, 58])
        #expect(Self.parts(CalendarTime.steppingMinute(date, by: 5, calendar: calendar)) == [2026, 11, 6, 23, 3])
        #expect(Self.parts(CalendarTime.steppingMinute(date, by: -59, calendar: calendar)) == [2026, 11, 6, 23, 59])
        #expect(Self.parts(CalendarTime.settingPM(false, of: date, calendar: calendar)) == [2026, 11, 6, 11, 58])
        #expect(CalendarTime.settingPM(true, of: date, calendar: calendar) == date)
        #expect(CalendarTime.zoneAbbreviation(date, calendar: calendar) == "EST")
        #expect(try CalendarTime.zoneAbbreviation(Self.date(2026, 7, 1), calendar: calendar) == "EDT")
    }
}
