// RunRowTextTests — D-21 run row text: start time formats, trigger labels (run_from, synthetic), durations.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Run row text")
struct RunRowTextTests {
    private static let locale = Locale(identifier: "en_US")
    private static let calendar = Calendar.fixed()

    private static func date(_ iso: String) throws -> Date {
        try #require(try? Date(iso, strategy: .iso8601))
    }

    @Test(
        "start time: today, yesterday, this year, another year (America/Chicago)",
        arguments: [
            ("2026-10-01T00:42:00Z", "7:42 PM"),
            ("2026-09-30T12:05:00Z", "7:05 AM"),
            ("2026-09-30T03:10:00Z", "Yesterday 10:10 PM"),
            ("2026-09-28T05:01:00Z", "Sep 28, 12:01 AM"),
            ("2026-09-16T03:03:00Z", "Sep 15, 10:03 PM"),
            ("2025-09-16T03:03:00Z", "Sep 15, 2025, 10:03 PM"),
        ]
    )
    func startTime(iso: String, expected: String) throws {
        let now = try Self.date("2026-10-01T00:45:00Z") // Sep 30, 7:45 PM in Chicago
        let text = try RunRowText.startTime(Self.date(iso), now: now, calendar: Self.calendar, locale: Self.locale)
        #expect(text == expected)
    }

    @Test("start time: the day boundary is the calendar's midnight, not 24 hours")
    func midnight() throws {
        let now = try Self.date("2026-09-30T05:01:00Z") // Sep 30, 12:01 AM
        let before = try Self.date("2026-09-30T04:59:00Z") // Sep 29, 11:59 PM
        #expect(
            RunRowText.startTime(before, now: now, calendar: Self.calendar, locale: Self.locale)
                == "Yesterday 11:59 PM"
        )
    }

    private static let flow = Flow(
        slug: "porch", name: "Porch",
        actions: [
            Action(slug: "motion", type: .deviceEvent, name: "Motion sensor"),
            Action(slug: "lamp", type: .deviceAction, name: "Porch lamp on"),
        ],
        edges: [Edge(from: "motion", to: "lamp")]
    )

    private func row(event: JSONValue?, triggerActionID: ActionID? = Self.flow.actions.first?.id) -> RunRow {
        RunRow(
            run: Run(
                flowID: Self.flow.id, flowVersion: 1, triggerActionID: triggerActionID, startedAt: UITest.t0,
                finishedAt: UITest.t0.addingTimeInterval(0.212)
            ),
            triggerEvent: event,
            triggerSlug: "motion"
        )
    }

    @Test("trigger label: the trigger action's current name")
    func triggerName() {
        #expect(RunRowText.trigger(row(event: ["value": true]), flow: Self.flow) == "Motion sensor")
        #expect(RunRowText.secondary(row(event: nil), flow: Self.flow, now: UITest.t0) == "Motion sensor · 212 ms")
    }

    @Test("trigger label: run_from names the action; synthetic reads Run now; run_from wins over synthetic")
    func runFromAndSynthetic() {
        #expect(RunRowText.trigger(row(event: ["run_from": "lamp"]), flow: Self.flow) == "Run from Porch lamp on")
        #expect(RunRowText.trigger(row(event: ["synthetic": true]), flow: Self.flow) == "Run now")
        #expect(
            RunRowText.trigger(row(event: ["synthetic": true, "run_from": "lamp"]), flow: Self.flow)
                == "Run from Porch lamp on"
        )
        #expect(RunRowText.trigger(row(event: ["run_from": "gone"]), flow: Self.flow) == "Run from gone")
        #expect(RunRowText.trigger(row(event: ["synthetic": false]), flow: Self.flow) == "Motion sensor")
    }

    @Test("trigger label: falls back to the recorded slug, then Send to Flow")
    func fallbacks() {
        var deleted = row(event: nil, triggerActionID: ActionID())
        #expect(RunRowText.trigger(deleted, flow: nil) == "motion")
        deleted.triggerSlug = nil
        deleted.run.triggerActionID = nil
        #expect(RunRowText.trigger(deleted, flow: Self.flow) == "Trigger")
        deleted.run.parentRunID = RunID()
        #expect(RunRowText.trigger(deleted, flow: Self.flow) == "Send to Flow")
    }

    @Test("duration: finished runs are fixed; a running run ticks with now")
    func duration() {
        var live = row(event: nil)
        live.run.status = .running
        live.run.finishedAt = nil
        #expect(live.durationMilliseconds(now: UITest.t0.addingTimeInterval(3)) == 3000)
        #expect(live.durationMilliseconds(now: UITest.t0.addingTimeInterval(4)) == 4000)
        #expect(row(event: nil).durationMilliseconds(now: UITest.t0.addingTimeInterval(60)).rounded() == 212)
    }

    @Test("a row built from executions knows its trigger event and executed types; folding adds more")
    func rowFromExecutions() throws {
        let flow = try RunsFixture.load("retry")
        var builder = RunBuilder(flow: flow, status: .running)
        let root = builder.add("sensor_reading", input: ["run_from": "lamp_on"])
        var row = RunRow(run: builder.run, executions: builder.executions)
        #expect(row.triggerEvent == ["run_from": "lamp_on"])
        #expect(row.actionTypes == [.deviceEvent])
        builder.add("lamp_on", after: root)
        try row.fold(#require(builder.executions.last))
        #expect(row.actionTypes == [.deviceEvent, .deviceAction])
        #expect(RunRowText.trigger(row, flow: flow) == "Run from Lamp on")
    }
}
