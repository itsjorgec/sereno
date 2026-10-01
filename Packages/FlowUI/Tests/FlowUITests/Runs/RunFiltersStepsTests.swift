// RunFiltersStepsTests — filters, the paging cursor rule, Steps-pane order and the D-22 auto-selection.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Run filters and paging")
struct RunFiltersTests {
    private static let calendar = Calendar.fixed()

    private func row(_ status: RunStatus, hoursAgo: Double, types: Set<ActionType> = []) -> RunRow {
        RunRow(
            run: Run(
                flowID: FlowID(), flowVersion: 1, status: status,
                startedAt: UITest.t0.addingTimeInterval(-hoursAgo * 3600)
            ),
            actionTypes: types
        )
    }

    @Test("status chips are a multi-select; all on by default; none shows nothing")
    func statuses() {
        var filters = RunFilters()
        #expect(filters.isDefault)
        #expect(filters.storeStatus == nil)
        filters.toggle(.succeeded)
        filters.toggle(.running)
        #expect(filters.statuses == [.failed, .aborted])
        #expect(filters.matches(row(.failed, hoursAgo: 1), now: UITest.t0, calendar: Self.calendar))
        #expect(!filters.matches(row(.succeeded, hoursAgo: 1), now: UITest.t0, calendar: Self.calendar))
        filters.toggle(.aborted)
        #expect(filters.storeStatus == .failed)
        filters.toggle(.failed)
        #expect(!filters.matches(row(.failed, hoursAgo: 1), now: UITest.t0, calendar: Self.calendar))
    }

    @Test("date: Today starts at local midnight; 7 days is a rolling week; All keeps everything")
    func dates() {
        // t0 is 7:00 AM in Chicago.
        let today = RunFilters(date: .today)
        #expect(today.matches(row(.succeeded, hoursAgo: 6.5), now: UITest.t0, calendar: Self.calendar))
        #expect(!today.matches(row(.succeeded, hoursAgo: 7.5), now: UITest.t0, calendar: Self.calendar))
        let week = RunFilters(date: .sevenDays)
        #expect(week.matches(row(.succeeded, hoursAgo: 24 * 6.9), now: UITest.t0, calendar: Self.calendar))
        #expect(!week.matches(row(.succeeded, hoursAgo: 24 * 7.1), now: UITest.t0, calendar: Self.calendar))
        #expect(RunFilters().matches(row(.succeeded, hoursAgo: 24 * 365), now: UITest.t0, calendar: Self.calendar))
        #expect(RunDateFilter.all.cutoff(now: UITest.t0, calendar: Self.calendar) == nil)
    }

    @Test("action type keeps runs in which that type executed (D-25)")
    func actionType() {
        let filters = RunFilters(actionType: .httpRequest)
        #expect(filters.matches(
            row(.succeeded, hoursAgo: 1, types: [.schedule, .httpRequest]), now: UITest.t0, calendar: Self.calendar
        ))
        #expect(!filters.matches(
            row(.succeeded, hoursAgo: 1, types: [.schedule]),
            now: UITest.t0,
            calendar: Self.calendar
        ))
        #expect(!filters.isDefault)
    }

    @Test("paging: the cursor reaches 1 ms past the last row unless strict; repeats are dropped")
    func paging() {
        let last = Run(flowID: FlowID(), flowVersion: 1, startedAt: UITest.t0)
        #expect(RunPaging.cursor(after: nil, strict: false) == nil)
        #expect(RunPaging.cursor(after: last, strict: false) == UITest.t0.addingTimeInterval(0.001))
        #expect(RunPaging.cursor(after: last, strict: true) == UITest.t0)
        let tie = Run(flowID: last.flowID, flowVersion: 1, startedAt: UITest.t0)
        #expect(RunPaging.newRuns([last, tie], excluding: [last.id]) == [tie])
    }

    @Test("paging: more only after a full page that has not crossed the date cutoff")
    func hasMore() {
        let runs = (0 ..< 3).map { Run(
            flowID: FlowID(),
            flowVersion: 1,
            startedAt: UITest.t0.addingTimeInterval(-Double($0))
        ) }
        #expect(RunPaging.hasMore(page: runs, limit: 3, cutoff: nil))
        #expect(!RunPaging.hasMore(page: runs, limit: 4, cutoff: nil))
        #expect(!RunPaging.hasMore(page: runs, limit: 3, cutoff: UITest.t0.addingTimeInterval(-1)))
        #expect(RunPaging.hasMore(page: runs, limit: 3, cutoff: UITest.t0.addingTimeInterval(-2)))
    }
}

@Suite("Run steps")
struct RunStepsTests {
    @Test("graph order: breadth-first from the triggers, unreachable actions last by position")
    func graphOrder() throws {
        var flow = try RunsFixture.load("fan-in")
        flow.actions.append(Action(slug: "orphan", type: .transform, name: "Orphan", position: Point(x: 0, y: -10)))
        #expect(RunSteps.graphOrder(flow) == ["sensor_reading", "left", "right", "alert", "orphan"])
    }

    @Test("steps follow graph order; fan-in arrivals stay together; retries read attempt N")
    func steps() throws {
        let flow = try RunsFixture.load("retry")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        run.add("lamp_on", after: root, status: .failed, attempt: 1)
        let second = run.add("lamp_on", after: root, attempt: 2)
        run.add("after_lamp", after: second)
        let steps = RunSteps.steps(run.executions.reversed(), flow: flow)
        #expect(steps.map(\.slug) == ["sensor_reading", "lamp_on", "lamp_on", "after_lamp"])
        #expect(steps.map(\.title) == ["Sensor reading", "Lamp on · attempt 1", "Lamp on · attempt 2", "After lamp"])
        #expect(steps.map(\.inputSlug) == ["trigger", "sensor_reading", "sensor_reading", "lamp_on"])
    }

    @Test("steps of a deleted action keep the recorded slug and come last")
    func deletedAction() throws {
        var flow = try RunsFixture.load("retry")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        run.add("lamp_on", after: root)
        flow.actions.removeAll { $0.slug == "lamp_on" }
        let steps = RunSteps.steps(run.executions, flow: flow)
        #expect(steps.last?.name == "lamp_on")
    }

    @Test(
        "D-22: failed (Error tab) beats aborted beats running beats the last executed (Output tab)",
        arguments: [
            ([ExecutionStatus.succeeded, .failed, .cancelled], 1, RunEventTab.error),
            ([.succeeded, .cancelled, .running], 1, .output),
            ([.succeeded, .succeeded, .running], 2, .output),
            ([.succeeded, .succeeded, .succeeded], 2, .output),
        ]
    )
    func autoSelect(statuses: [ExecutionStatus], expectedIndex: Int, tab: RunEventTab) throws {
        let flow = try RunsFixture.load("fan-out")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        let slugs: [Slug] = ["branch_a", "branch_b", "branch_c"]
        var ids: [ExecutionID] = []
        for (slug, status) in zip(slugs, statuses) {
            ids.append(run.add(slug, after: root, status: status))
        }
        let pick = try #require(RunSteps.mostRelevant(run.executions))
        #expect(pick.id == ids[expectedIndex])
        #expect(pick.tab == tab)
        #expect(RunSteps.mostRelevant([]) == nil)
    }

    @Test("event values per tab and their empty texts")
    func eventValues() throws {
        let flow = try RunsFixture.load("error-port")
        var run = RunBuilder(flow: flow, status: .failed)
        let root = run.add("sensor_reading")
        run.add("fetch_weather", after: root, status: .failed)
        let failed = try #require(run.executions.last)
        #expect(RunSteps.value(of: failed, tab: .input) == ["value": 75])
        #expect(RunSteps.value(of: failed, tab: .output) == nil)
        #expect(RunSteps.value(of: failed, tab: .error) == [
            "error": ["code": "boom", "message": "It broke.", "action": "fetch_weather"],
        ])
        #expect(RunSteps.emptyText(of: failed, tab: .output) == "No output: this step failed.")
        let first = try #require(run.executions.first)
        #expect(RunSteps.value(of: first, tab: .error) == nil)
        #expect(RunSteps.emptyText(of: first, tab: .error) == "No error for this execution.")
    }
}

@Suite("Run JSON")
struct RunJSONTests {
    @Test("run document: run header and steps in order, ISO dates, nulls for the missing")
    func document() throws {
        let flow = try RunsFixture.load("retry")
        var builder = RunBuilder(flow: flow, status: .failed)
        builder.run.error = RunError(code: "boom", message: "It broke.", action: "lamp_on")
        let root = builder.add("sensor_reading", output: ["v": 1])
        builder.add("lamp_on", after: root, status: .failed)
        let steps = RunSteps.steps(builder.executions, flow: flow)
        let json = RunJSON.run(builder.run, flow: flow, steps: steps)
        let run = try #require(json["run"]?.objectValue)
        #expect(run["flow"] == .string(flow.name))
        #expect(run["status"] == "failed")
        #expect(run["started_at"] == .string(builder.run.startedAt.formatted(.iso8601)))
        #expect(run["error"] == ["code": "boom", "message": "It broke.", "action": "lamp_on"])
        let list = try #require(json["steps"]?.arrayValue)
        #expect(list.count == 2)
        #expect(list[0]["slug"] == "sensor_reading")
        #expect(list[0]["output"] == ["v": 1])
        #expect(list[0]["error"] == .null)
        #expect(list[0]["attempt"] == 1)
        #expect(list[1]["status"] == "failed")
        #expect(list[1]["output"] == .null)
        #expect(list[1]["duration_ms"] == 5)
        #expect(CopyJSON.prettyString(json).contains("\"steps\""))
    }

    @Test("step JSON is just input, output and error")
    func stepIO() throws {
        let flow = try RunsFixture.load("retry")
        var builder = RunBuilder(flow: flow)
        builder.add("sensor_reading", input: ["a": 1], output: ["b": 2])
        let value = try RunJSON.stepIO(#require(builder.executions.first))
        #expect(value == ["input": ["a": 1], "output": ["b": 2], "error": .null])
    }
}
