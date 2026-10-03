// ScheduleSummaryTests — the readable line under the Schedule trigger's timing fields (D-47, task 7b.4).

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Inspector — schedule summary")
struct ScheduleSummaryTests {
    static func summary(_ config: [String: JSONValue]) -> String? {
        ScheduleSummary.make(config)?.line
    }

    @Test(
        "valid configs read as one sentence",
        arguments: [
            (["mode": "daily_at", "expression": "07:30"], "Every day at 07:30"),
            (["expression": "07:30"], "Every day at 07:30"),
            (
                ["mode": "daily_at", "expression": "07:00", "days_of_week": ["Mon", "Tue", "Wed", "Thu", "Fri"]],
                "Weekdays at 07:00"
            ),
            (["mode": "daily_at", "expression": "09:15", "days_of_week": ["sat", "sun"]], "Weekends at 09:15"),
            (["mode": "daily_at", "expression": "06:00", "days_of_week": ["Mon", "Wed"]], "Mon, Wed at 06:00"),
            (["mode": "daily_at", "expression": "06:00", "days_of_week": ["Tue"]], "Tuesdays at 06:00"),
            (["mode": "interval", "expression": "5m"], "Every 5 minutes"),
            (["mode": "interval", "expression": "1h"], "Every hour"),
            (["mode": "interval", "expression": "90"], "Every 90 seconds"),
            (["mode": "interval", "expression": "1h30m"], "Every 90 minutes"),
            (["mode": "sunset", "offset_minutes": 15], "At sunset, 15 min after"),
            (["mode": "sunrise", "offset_minutes": -10], "At sunrise, 10 min before"),
            (["mode": "sunrise"], "At sunrise"),
            (["mode": "sunset", "days_of_week": ["Mon", "Tue", "Wed", "Thu", "Fri"]], "At sunset, weekdays only"),
            (["mode": "cron", "expression": "0 7 * * 1-5"], "Weekdays at 07:00"),
            (["mode": "cron", "expression": "30 7 * * *"], "Every day at 07:30"),
            (["mode": "cron", "expression": "*/5 * * * *"], "Every 5 minutes"),
            (["mode": "cron", "expression": "* * * * *"], "Every minute"),
            (["mode": "cron", "expression": "0 * * * *"], "Every hour, on the hour"),
            (["mode": "cron", "expression": "15 * * * *"], "Every hour at :15"),
            (["mode": "cron", "expression": "0 */2 * * *"], "Every 2 hours"),
            (["mode": "cron", "expression": "0 22 * * 0,6"], "Weekends at 22:00"),
            (["mode": "cron", "expression": "0 8 * * 1"], "Mondays at 08:00"),
            (["mode": "cron", "expression": "0 9 1 * *"], "Monthly on day 1 at 09:00"),
            (["mode": "cron", "expression": "0 9 1 1 *"], "On a custom cron schedule"),
            (["mode": "cron", "expression": "0 9 * * mon-fri"], "On a custom cron schedule"),
            (
                ["mode": "daily_at", "expression": "07:30", "timezone": "Europe/Madrid"],
                "Every day at 07:30 (Europe/Madrid)"
            ),
            (["mode": "daily_at", "expression": "07:30", "timezone": "System"], "Every day at 07:30"),
        ] as [([String: JSONValue], String)]
    )
    func readable(config: [String: JSONValue], expected: String) {
        #expect(Self.summary(config) == expected)
        #expect(ScheduleSummary.make(config) == .text(expected))
    }

    @Test("an invalid cron shows the engine's own message")
    func invalidCron() throws {
        let config: [String: JSONValue] = ["mode": "cron", "expression": "0 7 *"]
        let engine = try #require(ScheduleConfig.issues(in: config).first { $0.field == "expression" })
        #expect(ScheduleSummary.make(config) == .invalid(engine.message))
        #expect(engine.message.hasPrefix("A cron expression has 5 fields"))
    }

    @Test("an invalid time or interval reads as a sentence")
    func invalidOthers() {
        guard case let .invalid(time)? = ScheduleSummary.make(["mode": "daily_at", "expression": "7:30"]) else {
            Issue.record("expected an invalid summary")
            return
        }
        #expect(time.hasPrefix("Expected a 24-hour time"))
        guard case let .invalid(interval)? = ScheduleSummary.make(["mode": "interval", "expression": "2s"]) else {
            Issue.record("expected an invalid summary")
            return
        }
        #expect(interval == "An interval must be at least 5 seconds.")
    }

    @Test("no summary while the timing field is empty")
    func empty() {
        #expect(ScheduleSummary.make(["mode": "cron"]) == nil)
        #expect(ScheduleSummary.make(["mode": "daily_at", "expression": " "]) == nil)
    }

    @Test("cron day-of-week fields map Sunday 0 and 7 alike")
    func cronSunday() {
        #expect(ScheduleSummary.cronWeekdays("0")?.phrase == "Sundays")
        #expect(ScheduleSummary.cronWeekdays("7")?.phrase == "Sundays")
        #expect(ScheduleSummary.cronWeekdays("1-5")?.phrase == "Weekdays")
        #expect(ScheduleSummary.cronWeekdays("x") == nil)
    }
}
