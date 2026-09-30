@testable import FlowEngine
import Foundation
import Testing

@Suite("CronExpression")
struct CronExpressionTests {
    typealias Fix = ScheduleFixture

    // MARK: - Parsing

    @Test("Every feature of the five-field dialect parses (ADR 0024)")
    func validExpressions() throws {
        let valid = [
            "* * * * *", "0 7 * * *", "*/15 * * * *", "1-30/5 * * * *", "0,15,30,45 * * * *",
            "0 9-17 * * mon-fri", "0 0 1 jan,jul *", "0 0 * JAN-MAR SUN", "30 6 * * 7", "0 0 * * 0",
            "0 0 29 2 *", "0\t0  *  *   *", "  0 0 * * *  ", "59 23 31 12 6", "0 0 * * 5-7", "0 0 1-31/10 * *",
        ]
        for text in valid {
            #expect(throws: Never.self, "\(text)") { try CronExpression(parsing: text) }
        }
    }

    @Test("Fields decode to the expected values")
    func fieldValues() throws {
        let expression = try CronExpression(parsing: "*/15 9-17/4 1,15 jan-mar mon-fri")
        #expect((0 ..< 60).filter(expression.minutes.contains) == [0, 15, 30, 45])
        #expect((0 ..< 24).filter(expression.hours.contains) == [9, 13, 17])
        #expect((1 ... 31).filter(expression.daysOfMonth.contains) == [1, 15])
        #expect((1 ... 12).filter(expression.months.contains) == [1, 2, 3])
        #expect((0 ... 7).filter(expression.daysOfWeek.contains) == [1, 2, 3, 4, 5])
        #expect(expression.minutes.isWildcard)
        #expect(!expression.daysOfMonth.isWildcard)
    }

    @Test("0 and 7 are both Sunday, alone and inside ranges")
    func sundayAliases() throws {
        let seven = try CronExpression(parsing: "0 0 * * 7")
        let zero = try CronExpression(parsing: "0 0 * * 0")
        let name = try CronExpression(parsing: "0 0 * * sun")
        #expect(seven == zero)
        #expect(zero == name)
        let weekend = try CronExpression(parsing: "0 0 * * 5-7")
        #expect((0 ... 7).filter(weekend.daysOfWeek.contains) == [0, 5, 6])
        #expect(!weekend.daysOfWeek.contains(7))
    }

    @Test("Names are case-insensitive three-letter abbreviations")
    func names() throws {
        #expect(try CronExpression(parsing: "0 0 * Dec FRI") == CronExpression(parsing: "0 0 * 12 5"))
        #expect(try CronExpression(parsing: "0 0 * jan-dec/3 *") == CronExpression(parsing: "0 0 * 1,4,7,10 *"))
    }

    @Test("Invalid expressions report a code and name the field", arguments: [
        ("@daily", CronError.Code.unsupported),
        ("@reboot", .unsupported),
        ("", .fieldCount),
        ("* * * *", .fieldCount),
        ("0 0 0 * * *", .fieldCount),
        ("1,,2 * * * *", .emptyItem),
        ("1, * * * *", .emptyItem),
        (",1 * * * *", .emptyItem),
        ("x * * * *", .invalidValue),
        ("-5 * * * *", .invalidValue),
        ("+5 * * * *", .invalidValue),
        ("0 0 * foo *", .invalidValue),
        ("0 0 * * monday", .invalidValue),
        ("0 0 jan * *", .invalidValue),
        ("60 * * * *", .outOfRange),
        ("0 24 * * *", .outOfRange),
        ("0 0 0 * *", .outOfRange),
        ("0 0 32 * *", .outOfRange),
        ("0 0 * 0 *", .outOfRange),
        ("0 0 * 13 *", .outOfRange),
        ("0 0 * * 8", .outOfRange),
        ("99999999999999999999 * * * *", .outOfRange),
        ("5-1 * * * *", .invalidRange),
        ("0 0 * * fri-mon", .invalidRange),
        ("*/0 * * * *", .invalidStep),
        ("*/x * * * *", .invalidStep),
        ("*/ * * * *", .invalidStep),
        ("1-5/2/3 * * * *", .invalidStep),
        ("5/10 * * * *", .invalidStep),
        ("*/99999999999999999999 * * * *", .invalidStep),
        ("0 0 L * *", .unsupported),
        ("0 0 15W * *", .unsupported),
        ("0 0 * * 5#3", .unsupported),
        ("0 0 ? * *", .unsupported),
        ("0 0 * * 5L", .unsupported),
    ])
    func invalidExpressions(text: String, code: CronError.Code) {
        #expect(throws: CronError.self) { try CronExpression(parsing: text) }
        do {
            _ = try CronExpression(parsing: text)
        } catch {
            #expect(error.code == code, "\(text): \(error.message)")
            #expect(!error.message.isEmpty)
        }
    }

    @Test("Messages name the offending field")
    func messages() {
        let cases: [(String, String)] = [
            ("0 24 * * *", "hour"), ("0 0 32 * *", "day of month"), ("0 0 * 13 *", "month"),
            ("0 0 * * 8", "day of week"), ("60 * * * *", "minute"),
        ]
        for (text, field) in cases {
            do {
                _ = try CronExpression(parsing: text)
                Issue.record("\(text) should not parse")
            } catch {
                #expect(error.message.contains(field), "\(error.message)")
            }
        }
        #expect(CronError.Code.allCases.count == 7)
    }

    // MARK: - Next occurrence

    @Test("Steps, lists and ranges enumerate in order")
    func basicSequence() {
        #expect(Fix.occurrences("*/15 * * * *", after: "2026-09-30T07:50:00-05:00", count: 4) == [
            "2026-09-30T08:00:00-05:00", "2026-09-30T08:15:00-05:00",
            "2026-09-30T08:30:00-05:00", "2026-09-30T08:45:00-05:00",
        ])
        #expect(Fix.occurrences("0 9-10 * * *", after: "2026-09-30T09:00:00-05:00", count: 3) == [
            "2026-09-30T10:00:00-05:00", "2026-10-01T09:00:00-05:00", "2026-10-01T10:00:00-05:00",
        ])
    }

    @Test("The search is strictly after the given instant, seconds included")
    func strictlyAfter() {
        let expression = Fix.cron("0 7 * * *")
        let exact = expression?.nextOccurrence(after: Fix.date("2026-09-30T07:00:00-05:00"), in: Fix.chicago)
        #expect(Fix.iso(exact) == "2026-10-01T07:00:00-05:00")
        let early = expression?.nextOccurrence(after: Fix.date("2026-09-30T06:59:30-05:00"), in: Fix.chicago)
        #expect(Fix.iso(early) == "2026-09-30T07:00:00-05:00")
    }

    @Test("Month and year roll over")
    func rollover() {
        #expect(Fix.occurrences("0 0 1 * *", after: "2026-12-15T00:00:00-06:00", count: 2) == [
            "2027-01-01T00:00:00-06:00", "2027-02-01T00:00:00-06:00",
        ])
        #expect(Fix.occurrences("0 0 31 * *", after: "2026-09-30T12:00:00-05:00", count: 3) == [
            "2026-10-31T00:00:00-05:00", "2026-12-31T00:00:00-06:00", "2027-01-31T00:00:00-06:00",
        ])
        #expect(Fix.occurrences("59 23 * * *", after: "2026-09-30T23:59:00-05:00", count: 1) == [
            "2026-10-01T23:59:00-05:00",
        ])
    }

    @Test("Feb 29 only exists in leap years")
    func leapDay() {
        #expect(Fix.occurrences("0 12 29 2 *", after: "2026-09-30T00:00:00-05:00", count: 2) == [
            "2028-02-29T12:00:00-06:00", "2032-02-29T12:00:00-06:00",
        ])
        #expect(CivilDateTime.daysInMonth(year: 2000, month: 2) == 29)
        #expect(CivilDateTime.daysInMonth(year: 1900, month: 2) == 28)
    }

    @Test("A date that never exists gives nil after the five-year bound")
    func neverExists() {
        #expect(Fix.cron("0 0 30 2 *")?.nextOccurrence(after: Fix.date("2026-01-01T00:00:00Z"), in: Fix.utc) == nil)
        #expect(Fix.cron("0 0 31 4 *")?.nextOccurrence(after: Fix.date("2026-01-01T00:00:00Z"), in: Fix.utc) == nil)
    }

    @Test("Vixie rule: restricted day-of-month OR restricted day-of-week")
    func vixieOr() {
        // The 1st of the month or any Monday.
        #expect(Fix.occurrences("0 0 1 * mon", after: "2026-09-26T12:00:00-05:00", count: 4) == [
            "2026-09-28T00:00:00-05:00", "2026-10-01T00:00:00-05:00",
            "2026-10-05T00:00:00-05:00", "2026-10-12T00:00:00-05:00",
        ])
        // A `*`-led day field makes it AND: every Monday only.
        #expect(Fix.occurrences("0 0 * * mon", after: "2026-09-26T12:00:00-05:00", count: 2) == [
            "2026-09-28T00:00:00-05:00", "2026-10-05T00:00:00-05:00",
        ])
        // `*/2` counts as a wildcard (Vixie DOM_STAR): odd days that are also Mondays.
        #expect(Fix.occurrences("0 0 */2 * mon", after: "2026-09-26T12:00:00-05:00", count: 2) == [
            "2026-10-05T00:00:00-05:00", "2026-10-19T00:00:00-05:00",
        ])
    }

    @Test("Spring forward: a match inside the skipped hour fires at the transition, once")
    func springForward() {
        // 2027-03-14 02:00 CST jumps to 03:00 CDT in America/Chicago.
        #expect(Fix.occurrences("30 2 * * *", after: "2027-03-13T12:00:00-06:00", count: 3) == [
            "2027-03-14T03:00:00-05:00", "2027-03-15T02:30:00-05:00", "2027-03-16T02:30:00-05:00",
        ])
        #expect(Fix.occurrences("*/30 * * * *", after: "2027-03-14T01:15:00-06:00", count: 4) == [
            "2027-03-14T01:30:00-06:00", "2027-03-14T03:00:00-05:00",
            "2027-03-14T03:30:00-05:00", "2027-03-14T04:00:00-05:00",
        ])
    }

    @Test("Fall back: a match inside the repeated hour fires once, on its first pass")
    func fallBack() {
        // 2026-11-01 02:00 CDT falls back to 01:00 CST.
        #expect(Fix.occurrences("30 1 * * *", after: "2026-10-31T12:00:00-05:00", count: 2) == [
            "2026-11-01T01:30:00-05:00", "2026-11-02T01:30:00-06:00",
        ])
        // Searching from inside the second pass skips to after the repeated hour.
        #expect(Fix.occurrences("*/20 * * * *", after: "2026-11-01T01:10:00-06:00", count: 2) == [
            "2026-11-01T02:00:00-06:00", "2026-11-01T02:20:00-06:00",
        ])
    }
}
