// ScheduleConfigTests — the Schedule trigger config against ADR 0024's grammar (PRD §7.1 T2).

import FlowEngine
import Foundation
import Testing

@Suite("ScheduleConfig")
struct ScheduleConfigTests {
    @Test("A full daily_at config decodes with every field")
    func dailyAt() throws {
        let decoded = try #require(ScheduleConfig(config: [
            "mode": "daily_at", "expression": "07:30", "timezone": "America/Chicago",
            "days_of_week": ["mon", "wed", "fri"], "catch_up": true, "offset_minutes": 0,
        ]))
        #expect(decoded.mode == .dailyAt)
        #expect(decoded.dailyAt?.hour == 7)
        #expect(decoded.dailyAt?.minute == 30)
        #expect(decoded.interval == nil)
        #expect(decoded.timezone == "America/Chicago")
        #expect(decoded.timeZone.identifier == "America/Chicago")
        #expect(decoded.daysOfWeek == [.mon, .wed, .fri])
        #expect(decoded.catchUp)
        #expect(ScheduleConfig.actionType == .schedule)
    }

    @Test("Defaults: daily_at mode, system zone, every day, no catch-up, zero offset")
    func defaults() throws {
        let decoded = try #require(ScheduleConfig(config: ["expression": "23:59"]))
        #expect(decoded.mode == .dailyAt)
        #expect(decoded.timezone == nil)
        #expect(decoded.timeZone == TimeZone.current)
        #expect(decoded.daysOfWeek.isEmpty)
        #expect(!decoded.catchUp)
        #expect(decoded.offsetMinutes == 0)
        #expect(ScheduleConfig(config: ["expression": "00:00", "timezone": ""])?.timezone == nil)
    }

    @Test("interval: the Delay duration grammar, at least 5 s (ADR 0024)")
    func interval() throws {
        #expect(try #require(ScheduleConfig(config: ["mode": "interval", "expression": "15m"])).interval?
            .seconds == 900)
        #expect(ScheduleConfig(config: ["mode": "interval", "expression": "5"])?.interval?.seconds == 5)
        let short = ConfigCheck.only(ScheduleConfig.self, ["mode": "interval", "expression": "4s"])
        #expect(short?.field == "expression")
        #expect(short?.message == "an interval must be at least 5 seconds.")
        let garbage = ConfigCheck.only(ScheduleConfig.self, ["mode": "interval", "expression": "often"])
        #expect(garbage?.message.contains("30s, 5m, 2h") == true)
    }

    @Test("cron: a non-empty string; syntax is task 3.3's parser")
    func cron() throws {
        let decoded = try #require(ScheduleConfig(config: ["mode": "cron", "expression": "0 */1 * * *"]))
        #expect(decoded.expression == "0 */1 * * *")
        #expect(ConfigCheck.only(ScheduleConfig.self, ["mode": "cron"])?.message == "is required.")
        #expect(ConfigCheck.only(ScheduleConfig.self, ["mode": "cron", "expression": " "])?.message
            == "must not be empty.")
        #expect(ConfigCheck.fields(ScheduleConfig.self, ["mode": "cron", "expression": 5]) == ["expression"])
    }

    @Test("Solar modes ignore expression and read offset_minutes")
    func solar() throws {
        let sunrise = try #require(ScheduleConfig(config: ["mode": "sunrise", "offset_minutes": -30]))
        #expect(sunrise.mode == .sunrise)
        #expect(sunrise.offsetMinutes == -30)
        #expect(sunrise.expression == nil)
        #expect(ScheduleConfig(config: ["mode": "sunset", "expression": 42])?.expression == nil)
        #expect(ConfigCheck.fields(ScheduleConfig.self, ["mode": "sunset", "offset_minutes": 1.5]) == [
            "offset_minutes",
        ])
    }

    @Test("daily_at is HH:mm, two digits each, 00:00–23:59", arguments: [
        "7:30", "24:00", "12:60", "12:3", "1230", "12:30:00", "ab:cd", "", "１２:３０", "-1:30",
    ])
    func badTimes(text: String) {
        let issue = ConfigCheck.only(ScheduleConfig.self, ["mode": "daily_at", "expression": .string(text)])
        #expect(issue?.field == "expression")
    }

    @Test("Time zone, days of week, catch-up and mode issues")
    func issues() {
        let zone = ConfigCheck.only(ScheduleConfig.self, ["expression": "07:00", "timezone": "Mars/Olympus"])
        #expect(zone?.field == "timezone")
        #expect(zone?.message == "\"Mars/Olympus\" is not a known time zone identifier.")
        let days = ConfigCheck.only(ScheduleConfig.self, ["expression": "07:00", "days_of_week": ["Mon", "Xyz"]])
        #expect(days?.field == "days_of_week[1]")
        #expect(days?.message.hasSuffix("got \"Xyz\".") == true, "the message quotes the text as written")
        #expect(ConfigCheck.fields(ScheduleConfig.self, ["expression": "07:00", "days_of_week": "mon"]) == [
            "days_of_week",
        ])
        #expect(ConfigCheck.fields(ScheduleConfig.self, ["expression": "07:00", "catch_up": "yes"]) == ["catch_up"])
        #expect(ConfigCheck.only(ScheduleConfig.self, ["expression": "07:00", "catch_up": "yes"])?.message
            == "expected a boolean, got string.")
        #expect(ConfigCheck.fields(ScheduleConfig.self, ["mode": "hourly"]) == ["mode", "expression"])
        #expect(ScheduleConfig(config: ["mode": "hourly"]) == nil)
    }

    @Test("Day names match in any case: the inspector writes Mon", arguments: [
        ("mon", ScheduleConfig.Weekday.mon), ("Mon", .mon), ("MON", .mon), ("sUn", .sun), ("Fri", .fri),
    ])
    func dayCase(name: String, day: ScheduleConfig.Weekday) {
        #expect(ScheduleConfig(config: ["expression": "07:00", "days_of_week": [.string(name)]])?.daysOfWeek == [day])
    }

    @Test("Time zone: empty and System (any case) are the system zone; unknown ids are rejected", arguments: [
        ("", true), ("System", true), ("system", true), ("SYSTEM", true), ("Asia/Tokyo", false), (
            "Europe/Madrid",
            false
        ),
    ])
    func systemZone(text: String, isSystem: Bool) throws {
        let decoded = try #require(ScheduleConfig(config: ["expression": "07:00", "timezone": .string(text)]))
        #expect((decoded.timezone == nil) == isSystem)
        if isSystem {
            #expect(decoded.timeZone == TimeZone.current)
        } else {
            #expect(decoded.timeZone.identifier == text)
        }
    }

    @Test("Every weekday name is lowercase three letters")
    func weekdays() {
        #expect(ScheduleConfig.Weekday.allCases.map(\.rawValue) == ["mon", "tue", "wed", "thu", "fri", "sat", "sun"])
    }

    @Test("Declared output shape (PRD §7.1 T2 Emits)")
    func shape() {
        #expect(ConfigCheck.keys(ScheduleConfig.declaredOutputShape) == ["scheduled_for", "fired_at", "mode"])
    }
}
