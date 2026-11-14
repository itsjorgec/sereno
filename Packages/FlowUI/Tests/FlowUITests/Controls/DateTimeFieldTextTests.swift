// DateTimeFieldTextTests — the date-time field's text (D-121): the medium date and short time it shows, what typed text
// it reads (its own format, the Mac's date-and-time formats, a date alone keeping the time), that garbage is refused
// (the field then puts the last good value back) and that a value outside the range is clamped. Locale and zone are
// pinned.

@testable import FlowUI
import Foundation
import Testing

@Suite("DateTimeField text")
struct DateTimeFieldTextTests {
    static let us = Locale(identifier: "en_US")
    static let britain = Locale(identifier: "en_GB")
    static let chicago = TimeZone(identifier: "America/Chicago") ?? .gmt
    static let calendar = CalendarMonth.calendar(locale: us, timeZone: chicago)

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute
        )))
    }

    /// The Mac writes a narrow no-break space before AM / PM; people type a plain one.
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    static func parse(_ text: String, previous: Date, range: ClosedRange<Date>? = nil) -> Date? {
        DateTimeFieldText.parse(text, previous: previous, range: range, locale: us, timeZone: chicago)
    }

    @Test("shows the medium date and the short time joined by a comma")
    func format() throws {
        let text = try DateTimeFieldText.format(Self.date(2026, 11, 6, 23, 27), locale: Self.us, timeZone: Self.chicago)
        #expect(Self.plain(text) == "Nov 6, 2026, 11:27 PM")
        let british = try DateTimeFieldText.format(
            Self.date(2026, 11, 6, 23, 27), locale: Self.britain, timeZone: Self.chicago
        )
        #expect(british == "6 Nov 2026, 23:27")
    }

    @Test("reads its own text back, with the Mac's or a plain space before PM")
    func roundTrip() throws {
        let date = try Self.date(2026, 11, 6, 23, 27)
        let previous = try Self.date(2020, 1, 1)
        let text = DateTimeFieldText.format(date, locale: Self.us, timeZone: Self.chicago)
        #expect(Self.parse(text, previous: previous) == date)
        #expect(Self.parse(Self.plain(text), previous: previous) == date)
        #expect(Self.parse("  Nov 6, 2026, 11:27 PM ", previous: previous) == date)
    }

    @Test("reads the Mac's other formats: short date and time, 'at', long date")
    func otherFormats() throws {
        let date = try Self.date(2026, 11, 6, 23, 27)
        let previous = try Self.date(2020, 1, 1)
        #expect(Self.parse("11/6/26, 11:27 PM", previous: previous) == date)
        #expect(Self.parse("Nov 6, 2026 at 11:27 PM", previous: previous) == date)
        #expect(Self.parse("November 6, 2026 at 11:27 PM", previous: previous) == date)
    }

    @Test("a date without a time keeps the previous value's time of day")
    func dateOnly() throws {
        let previous = try Self.date(2026, 1, 3, 10, 15)
        #expect(try Self.parse("Nov 6, 2026", previous: previous) == Self.date(2026, 11, 6, 10, 15))
        #expect(try Self.parse("11/6/26", previous: previous) == Self.date(2026, 11, 6, 10, 15))
        #expect(try Self.parse("November 6, 2026", previous: previous) == Self.date(2026, 11, 6, 10, 15))
    }

    @Test("garbage, an empty field and an impossible date are refused, so the field restores its value")
    func garbage() throws {
        let previous = try Self.date(2026, 1, 3, 10, 15)
        #expect(Self.parse("tomorrow-ish", previous: previous) == nil)
        #expect(Self.parse("", previous: previous) == nil)
        #expect(Self.parse("   ", previous: previous) == nil)
        #expect(Self.parse("Feb 30, 2026", previous: previous) == nil)
        #expect(Self.parse("Nov 6, 2026, 25:00", previous: previous) == nil)
    }

    @Test("a value outside the range is clamped into it")
    func clamps() throws {
        let previous = try Self.date(2026, 11, 10, 12)
        let range = try Self.date(2026, 11, 1) ... Self.date(2026, 11, 30, 23, 59)
        #expect(Self.parse("Dec 25, 2026, 9:00 AM", previous: previous, range: range) == range.upperBound)
        #expect(Self.parse("Jan 1, 2020", previous: previous, range: range) == range.lowerBound)
        #expect(try Self.parse("Nov 6, 2026, 9:00 AM", previous: previous, range: range) == Self.date(2026, 11, 6, 9))
    }
}
