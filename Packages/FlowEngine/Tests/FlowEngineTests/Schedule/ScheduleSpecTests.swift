@testable import FlowEngine
import Foundation
import Testing

@Suite("ScheduleSpec")
struct ScheduleSpecTests {
    typealias Fix = ScheduleFixture

    private func issues(_ config: [String: JSONValue], hasLocation: Bool = true) -> [ConfigIssue] {
        do {
            _ = try ScheduleSpec.parse(config, hasLocation: hasLocation)
            return []
        } catch {
            return error.issues
        }
    }

    @Test("Every mode parses with its expression")
    func validModes() throws {
        let configs: [[String: JSONValue]] = [
            ["mode": "cron", "expression": "*/5 * * * *"],
            ["mode": "interval", "expression": "30s"],
            ["mode": "interval", "expression": "90"],
            ["mode": "interval", "expression": 5],
            ["mode": "daily_at", "expression": "23:59", "catch_up": true],
            ["mode": "sunrise", "offset_minutes": -45, "timezone": "Europe/Madrid"],
            ["mode": "sunset", "offset_minutes": nil, "timezone": nil, "catch_up": nil, "days_of_week": nil],
            ["mode": "sunset", "days_of_week": [], "on_error": "stop"],
        ]
        for config in configs {
            #expect(issues(config).isEmpty, "\(config)")
        }
        let spec = try ScheduleSpec.parse(
            ["mode": "daily_at", "expression": "07:05", "catch_up": true],
            hasLocation: false
        )
        #expect(spec.catchUp)
        #expect(spec.timeZone == .current)
        #expect(spec.daysOfWeek == nil)
        #expect(try spec.rule == .cron(CronExpression(parsing: "5 7 * * *")))
    }

    static let invalidCases: [([String: JSONValue], String)] = [
        (["expression": "x"], "mode"),
        (["mode": "hourly"], "mode"),
        (["mode": 3], "mode"),
        (["mode": "cron"], "expression"),
        (["mode": "cron", "expression": "0 0 * *"], "expression"),
        (["mode": "interval", "expression": "4s"], "expression"),
        (["mode": "interval", "expression": 4.9], "expression"),
        (["mode": "interval", "expression": "5d"], "expression"),
        (["mode": "interval", "expression": "m"], "expression"),
        (["mode": "interval", "expression": "-5m"], "expression"),
        (["mode": "interval", "expression": "9999999999s"], "expression"),
        (["mode": "interval", "expression": true], "expression"),
        (["mode": "interval"], "expression"),
        (["mode": "daily_at", "expression": "7:30"], "expression"),
        (["mode": "daily_at", "expression": "24:00"], "expression"),
        (["mode": "daily_at", "expression": "12:60"], "expression"),
        (["mode": "daily_at", "expression": "12:30:00"], "expression"),
        (["mode": "daily_at", "expression": "ab:cd"], "expression"),
        (["mode": "daily_at", "expression": 730], "expression"),
        (["mode": "sunrise", "offset_minutes": 1.5], "offset_minutes"),
        (["mode": "sunrise", "offset_minutes": 1441], "offset_minutes"),
        (["mode": "sunrise", "offset_minutes": "10"], "offset_minutes"),
        (["mode": "cron", "expression": "* * * * *", "timezone": "Nowhere/City"], "timezone"),
        (["mode": "cron", "expression": "* * * * *", "timezone": 5], "timezone"),
        (["mode": "cron", "expression": "* * * * *", "days_of_week": "mon"], "days_of_week"),
        (["mode": "cron", "expression": "* * * * *", "days_of_week": [8]], "days_of_week[0]"),
        (["mode": "cron", "expression": "* * * * *", "days_of_week": [1.5]], "days_of_week[0]"),
        (["mode": "cron", "expression": "* * * * *", "days_of_week": ["mon", "funday"]], "days_of_week[1]"),
        (["mode": "cron", "expression": "* * * * *", "days_of_week": [nil]], "days_of_week[0]"),
        (["mode": "cron", "expression": "* * * * *", "catch_up": 1], "catch_up"),
    ]

    @Test("Invalid fields each produce an issue", arguments: invalidCases)
    func invalidFields(config: [String: JSONValue], field: String) {
        #expect(issues(config).map(\.field) == [field])
    }

    @Test("A solar mode without a location is an issue on mode")
    func solarNeedsLocation() {
        #expect(issues(["mode": "sunset"], hasLocation: false).map(\.field) == ["mode"])
        #expect(issues(["mode": "cron", "expression": "* * * * *"], hasLocation: false).isEmpty)
    }

    @Test("days_of_week accepts names, full names and 0–7 with 7 as Sunday")
    func dayNames() throws {
        let spec = try ScheduleSpec.parse(
            ["mode": "interval", "expression": "1h", "days_of_week": ["MON", "tuesday", 7, 0, 3]],
            hasLocation: true
        )
        #expect(spec.daysOfWeek == [0, 1, 2, 3])
    }

    @Test("The Delay duration grammar")
    func durations() {
        #expect(IntervalDuration.seconds("30s") == 30)
        #expect(IntervalDuration.seconds("5m") == 300)
        #expect(IntervalDuration.seconds("2h") == 7200)
        #expect(IntervalDuration.seconds("45") == 45)
        #expect(IntervalDuration.seconds(.number(12.5)) == 12.5)
        #expect(IntervalDuration.seconds(.number(-1)) == nil)
        #expect(IntervalDuration.seconds(.number(.infinity)) == nil)
        #expect(IntervalDuration.seconds(nil) == nil)
        #expect(IntervalDuration.seconds("") == nil)
        #expect(IntervalDuration.seconds("s") == nil)
        #expect(IntervalDuration.seconds("1.5m") == nil)
    }

    @Test("latestOccurrence finds the most recent occurrence in (start, end], dense or sparse")
    func latest() throws {
        let yearly = try ScheduleSpec.parse(
            ["mode": "cron", "expression": "0 0 1 1 *", "timezone": "UTC"], hasLocation: true
        )
        let start = Fix.date("2020-06-01T00:00:00Z")
        let end = Fix.date("2026-09-30T00:00:00Z")
        #expect(yearly.latestOccurrence(after: start, through: end, enabledAt: start, location: nil)
            == Fix.date("2026-01-01T00:00:00Z"))
        // Nothing in the window.
        let recent = Fix.date("2026-02-01T00:00:00Z")
        #expect(yearly.latestOccurrence(after: recent, through: end, enabledAt: recent, location: nil) == nil)
        // Nothing in five years either.
        let ancient = Fix.date("2010-06-01T00:00:00Z")
        let never = try ScheduleSpec.parse(
            ["mode": "cron", "expression": "0 0 1 1 *", "timezone": "UTC", "days_of_week": ["mon"]],
            hasLocation: true
        )
        #expect(never.latestOccurrence(
            after: ancient, through: Fix.date("2012-12-31T00:00:00Z"), enabledAt: ancient, location: nil
        ) == nil)
        // A dense schedule is found in the first window.
        let minutely = try ScheduleSpec.parse(["mode": "cron", "expression": "* * * * *"], hasLocation: true)
        #expect(minutely.latestOccurrence(after: start, through: end, enabledAt: start, location: nil) == end)
    }

    @Test("A schedule with nothing in reach has no next occurrence")
    func nothingInReach() throws {
        let impossible = try ScheduleSpec.parse(
            ["mode": "cron", "expression": "0 0 30 2 *"], hasLocation: true
        )
        #expect(impossible.nextOccurrence(after: Fix.date("2026-01-01T00:00:00Z"), enabledAt: .now, location: nil)
            == nil)
        let solar = try ScheduleSpec.parse(["mode": "sunrise"], hasLocation: true)
        #expect(solar.nextOccurrence(after: .now, enabledAt: .now, location: nil) == nil)
        // Exhausting the filter budget: Feb 29 falling on a Monday is rare.
        let rare = try ScheduleSpec.parse(
            ["mode": "cron", "expression": "0 0 29 2 *", "timezone": "UTC", "days_of_week": ["mon"]],
            hasLocation: true
        )
        #expect(rare.nextOccurrence(after: Fix.date("2026-01-01T00:00:00Z"), enabledAt: .now, location: nil)
            == Fix.date("2044-02-29T00:00:00Z"))
    }

    @Test("Civil arithmetic round-trips and handles zones without DST")
    func civil() {
        let tokyo = Fix.zone("Asia/Tokyo")
        let instant = Fix.date("2026-09-30T23:30:00Z")
        let civil = CivilDateTime(instant, in: tokyo)
        #expect(civil == CivilDateTime(year: 2026, month: 10, day: 1, hour: 8, minute: 30))
        #expect(civil.instant(in: tokyo) == instant)
        #expect(civil.weekday == 4)
        #expect(CivilDateTime.midnight(ofDay: 0) == CivilDateTime(year: 1970, month: 1, day: 1))
        #expect(CivilDateTime.days(fromCivil: 1969, 12, 31) == -1)
        #expect(CivilDateTime(Fix.date("1969-12-31T23:59:30Z"), in: Fix.utc).year == 1969)
        #expect(CivilDateTime.floorDivide(-1, 7) == -1)
    }
}
