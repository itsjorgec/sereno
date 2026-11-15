// CalendarTimeFieldTests — the date-time picker's hour and minute fields are sized from their font (D-121), so two
// digits never truncate, and the AM/PM segment follows the Mac's 12- or 24-hour setting through the locale.

@testable import FlowUI
import Foundation
import Testing

@Suite("CalendarTimeField")
struct CalendarTimeFieldTests {
    @Test("the width holds two digits and the padding on both sides, and never undercuts the token")
    func widthFitsDigits() {
        let digits = CalendarTimeFieldMetrics.digitsWidth()
        let width = CalendarTimeFieldMetrics.width()
        #expect(digits > 0)
        #expect(width >= digits + 2 * CalendarTimeFieldMetrics.padding)
        #expect(width >= DesignTokens.Metrics.calendarTimeFieldWidth)
        #expect(width == width.rounded(.up))
    }

    @Test("a larger font gets a wider field")
    func widthFollowsFont() {
        #expect(CalendarTimeFieldMetrics.width(fontSize: 24) > CalendarTimeFieldMetrics.width(fontSize: 13))
    }

    @Test("a 12-hour locale shows AM/PM and a 24-hour setting on the same language hides it")
    func hourCycle() {
        #expect(CalendarTime.uses12Hour(Locale(identifier: "en_US")))
        #expect(!CalendarTime.uses12Hour(Locale(identifier: "en_US@hours=h23")))
        #expect(CalendarTime.uses12Hour(Locale(identifier: "de_DE@hours=h12")))
        #expect(!CalendarTime.uses12Hour(Locale(identifier: "de_DE")))
    }
}
