import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// A saved sample Flow plus a repository over the same database.
struct RunFixture {
    let runs: RunRepository
    let flow: Flow

    static func make(payloadLimit: Int = PayloadTruncation.limitBytes) async throws -> RunFixture {
        let database = try AppDatabase.inMemory()
        let flow = try await FlowRepository(database: database).save(SampleFlow.eveningMotionLights, at: instant())
        return RunFixture(runs: RunRepository(database: database, payloadLimit: payloadLimit), flow: flow)
    }

    func action(_ slug: Slug) throws -> Action {
        try #require(flow.action(slug))
    }

    /// A finished run started at `start` seconds, with one trigger execution carrying `payload`.
    @discardableResult
    func finishedRun(
        at start: Double,
        status: RunStatus = .succeeded,
        payload: JSONValue = ["n": 1],
        flowID: FlowID? = nil
    ) async throws -> Run {
        let run = Run(
            flowID: flowID ?? flow.id,
            flowVersion: flow.version,
            triggerActionID: SampleFlow.actionID(1),
            status: status,
            startedAt: instant(start),
            finishedAt: status == .running ? nil : instant(start + 1)
        )
        try await runs.recordRunStarted(run)
        let execution = try ActionExecution(
            runID: run.id,
            actionID: action("motion_detected").id,
            actionSlug: "motion_detected",
            actionType: .deviceEvent,
            status: status == .running ? .running : .succeeded,
            input: payload,
            output: status == .running ? nil : payload,
            startedAt: instant(start)
        )
        try await runs.recordExecutionStarted(execution)
        return run
    }
}

@Suite("RunRepository records")
struct RunRepositoryRecordTests {
    @Test("record writes survive the caller's cancellation (ADR 0023 §6: the aborted row always lands)")
    func writesSurviveCancellation() async throws {
        let database = try AppDatabase.inMemory()
        let flow = try await FlowRepository(database: database).save(Flow(slug: "c", name: "C"))
        let runs = RunRepository(database: database)
        let run = Run(
            flowID: flow.id,
            flowVersion: flow.version,
            status: .aborted,
            startedAt: Date(),
            finishedAt: Date()
        )
        let task = Task { try await runs.recordRunFinished(run) }
        task.cancel()
        try await task.value
        #expect(try await runs.run(id: run.id)?.status == .aborted)
    }

    @Test("a run tree round-trips with parent links, ports, retries and errors (ADR 0023 §6)")
    func runTreeRoundTrip() async throws {
        let fixture = try await RunFixture.make()
        var run = Run(
            flowID: fixture.flow.id,
            flowVersion: 14,
            triggerActionID: SampleFlow.actionID(1),
            startedAt: instant(),
            parentRunID: RunID(),
            depth: 1
        )
        try await fixture.runs.recordRunStarted(run)
        #expect(try await fixture.runs.run(id: run.id) == run)

        let trigger = try ActionExecution(
            runID: run.id, actionID: fixture.action("motion_detected").id, actionSlug: "motion_detected",
            actionType: .deviceEvent,
            status: .succeeded, input: ["value": true], output: ["value": true],
            startedAt: instant(0.001), finishedAt: instant(0.002)
        )
        let condition = try ActionExecution(
            runID: run.id, actionID: fixture.action("after_sunset").id, actionSlug: "after_sunset",
            actionType: .condition,
            parentExecutionID: trigger.id, port: .default, status: .succeeded, input: ["value": true],
            output: ["result": true], startedAt: instant(0.003), finishedAt: instant(0.004)
        )
        var lamp = try ActionExecution(
            runID: run.id, actionID: fixture.action("lamp_on").id, actionSlug: "lamp_on", actionType: .deviceAction,
            parentExecutionID: condition.id, port: .true, input: ["result": true], startedAt: instant(0.005)
        )
        let retry = try ActionExecution(
            runID: run.id, actionID: fixture.action("lamp_on").id, actionSlug: "lamp_on", actionType: .deviceAction,
            parentExecutionID: condition.id, port: .true, status: .succeeded, input: ["result": true],
            output: ["verified": true], startedAt: instant(1.005), finishedAt: instant(1.5), attempt: 2
        )
        for execution in [trigger, condition, lamp] {
            try await fixture.runs.recordExecutionStarted(execution)
        }
        lamp.status = .failed
        lamp.finishedAt = instant(0.5)
        lamp.error = RunError(code: "device_unreachable", message: "No answer.", action: "lamp_on")
        try await fixture.runs.recordExecutionFinished(lamp)
        try await fixture.runs.recordExecutionStarted(retry)
        run.status = .succeeded
        run.finishedAt = instant(2)
        try await fixture.runs.recordRunFinished(run)

        #expect(try await fixture.runs.run(id: run.id) == run)
        #expect(try await fixture.runs.executions(of: run.id) == [trigger, condition, lamp, retry])
        #expect(try await fixture.runs.actionTypes(executedIn: run.id) == [.deviceEvent, .deviceAction, .condition])
        #expect(try await fixture.runs.run(id: RunID()) == nil)
    }

    @Test("an execution keeps its action type after the action is deleted from the Flow (PRD §9.1)")
    func typeSurvivesActionDeletion() async throws {
        let fixture = try await RunFixture.make()
        let run = try await fixture.finishedRun(at: 0)
        var execution = try #require(try await fixture.runs.executions(of: run.id).first)
        var edited = fixture.flow
        edited.actions.removeAll { $0.slug == "motion_detected" }
        edited.edges.removeAll { $0.from == "motion_detected" }
        try await FlowRepository(database: fixture.runs.database).save(edited)
        execution.status = .failed
        try await fixture.runs.recordExecutionFinished(execution)
        #expect(try await fixture.runs.actionTypes(executedIn: run.id) == [.deviceEvent])
        #expect(try await fixture.runs.executions(of: run.id) == [execution])
    }

    @Test("stored payloads over the limit are replaced by the truncation marker (PRD §9.1)")
    func payloadTruncationInStore() async throws {
        let fixture = try await RunFixture.make(payloadLimit: 64)
        let big: JSONValue = ["text": .string(String(repeating: "x", count: 100))]
        let run = try await fixture.finishedRun(at: 0, payload: big)
        let stored = try #require(try await fixture.runs.executions(of: run.id).first)
        let marker: JSONValue = ["$truncated": true, "bytes": .number(Double(big.description.utf8.count))]
        #expect(stored.input == marker)
        #expect(stored.output == marker)
        #expect(PayloadTruncation.isMarker(stored.input))

        let small = try await fixture.finishedRun(at: 10, payload: ["n": 1])
        #expect(try await fixture.runs.executions(of: small.id).first?.input == ["n": 1])
    }

    @Test("a truncated error reads back as payload_truncated rather than failing the run")
    func truncatedErrorReadsBack() async throws {
        let fixture = try await RunFixture.make(payloadLimit: 64)
        let run = try await fixture.finishedRun(at: 0)
        var execution = try #require(try await fixture.runs.executions(of: run.id).first)
        execution.status = .failed
        execution.error = RunError(code: "http_error", message: String(repeating: "m", count: 200))
        try await fixture.runs.recordExecutionFinished(execution)
        let stored = try #require(try await fixture.runs.executions(of: run.id).first)
        #expect(stored.error?.code == "payload_truncated")
    }
}

@Suite("Payload truncation")
struct PayloadTruncationTests {
    /// A string payload whose JSON text is exactly `bytes` long (two bytes go to the quotes).
    private func payload(bytes: Int) -> JSONValue {
        .string(String(repeating: "a", count: bytes - 2))
    }

    @Test("a payload of exactly the limit is kept; one byte more is truncated")
    func boundary() {
        let limit = PayloadTruncation.limitBytes
        #expect(limit == 262_144)
        let atLimit = payload(bytes: limit)
        #expect(PayloadTruncation.truncate(atLimit) == atLimit)
        #expect(PayloadTruncation.truncate(payload(bytes: limit + 1)) == ["$truncated": true, "bytes": 262_145])
    }

    @Test("bytes are UTF-8 bytes of the stored text, not characters")
    func countsUTF8Bytes() {
        let value: JSONValue = .string("ééé") // 6 bytes of UTF-8 + 2 quotes
        #expect(PayloadTruncation.truncate(value, limitBytes: 8) == value)
        #expect(PayloadTruncation.truncate(value, limitBytes: 7) == ["$truncated": true, "bytes": 8])
    }

    @Test("small scalars and structures pass through unchanged", arguments: [
        JSONValue.null, true, 1, "x", [1, 2], ["a": ["b": 1]],
    ])
    func passThrough(value: JSONValue) {
        #expect(PayloadTruncation.truncate(value) == value)
        #expect(PayloadTruncation.isMarker(value) == false)
    }
}

@Suite("RunRepository queries and maintenance")
struct RunRepositoryQueryTests {
    @Test("runs are listed newest first and filter by Flow, status, action type, date and limit (PRD §11.8)")
    func filters() async throws {
        let fixture = try await RunFixture.make()
        let other = try await FlowRepository(database: fixture.runs.database)
            .save(Flow(slug: "other", name: "Other"), at: instant())
        let first = try await fixture.finishedRun(at: 0)
        let failed = try await fixture.finishedRun(at: 10, status: .failed)
        let third = try await fixture.finishedRun(at: 20)
        let foreign = Run(flowID: other.id, flowVersion: 1, status: .succeeded, startedAt: instant(30))
        try await fixture.runs.recordRunStarted(foreign)

        let repository = fixture.runs
        #expect(try await repository.runs().map(\.id) == [foreign.id, third.id, failed.id, first.id])
        #expect(try await repository.runs(flowID: fixture.flow.id).map(\.id) == [third.id, failed.id, first.id])
        #expect(try await repository.runs(status: .failed).map(\.id) == [failed.id])
        #expect(try await repository.runs(actionType: .deviceEvent).map(\.id) == [third.id, failed.id, first.id])
        #expect(try await repository.runs(actionType: .store).isEmpty)
        #expect(try await repository.runs(before: instant(20)).map(\.id) == [failed.id, first.id])
        #expect(try await repository.runs(flowID: fixture.flow.id, limit: 2).map(\.id) == [third.id, failed.id])
        #expect(try await repository.runs(flowID: fixture.flow.id, status: .succeeded, before: instant(20))
            .map(\.id) == [first.id])
    }

    @Test("the per-Flow newest-first query walks idx_runs_flow_id_started_at with no sort step")
    func flowQueryUsesIndex() async throws {
        let database = try AppDatabase.inMemory()
        let plan = try await database.read { db -> String in
            let rows = try Row.fetchAll(db, sql: """
            EXPLAIN QUERY PLAN SELECT * FROM runs WHERE flow_id = ? ORDER BY started_at DESC LIMIT 50
            """, arguments: ["x"])
            return rows.compactMap { $0["detail"] as String? }.joined(separator: "\n")
        }
        #expect(plan.contains("idx_runs_flow_id_started_at"), "plan was: \(plan)")
        #expect(plan.contains("TEMP B-TREE") == false, "plan was: \(plan)")
    }

    @Test("markInterruptedRuns aborts running runs with app_restart and cancels their executions (ADR 0023 §4)")
    func markInterrupted() async throws {
        let fixture = try await RunFixture.make()
        let done = try await fixture.finishedRun(at: 0)
        let hungA = try await fixture.finishedRun(at: 10, status: .running)
        let hungB = try await fixture.finishedRun(at: 20, status: .running)

        #expect(try await fixture.runs.markInterruptedRuns(at: instant(100)) == 2)
        for id in [hungA.id, hungB.id] {
            let run = try #require(try await fixture.runs.run(id: id))
            #expect(run.status == .aborted)
            #expect(run.finishedAt == instant(100))
            #expect(run.error?.code == "app_restart")
            let execution = try #require(try await fixture.runs.executions(of: id).first)
            #expect(execution.status == .cancelled)
            #expect(execution.finishedAt == instant(100))
        }
        #expect(try await fixture.runs.run(id: done.id) == done)
        #expect(try await fixture.runs.markInterruptedRuns(at: instant(200)) == 0)
    }

    @Test("prune deletes runs older than the cutoff, never running ones, with their executions (PRD §9.1)")
    func pruneByAge() async throws {
        let fixture = try await RunFixture.make()
        _ = try await fixture.finishedRun(at: 0)
        let hung = try await fixture.finishedRun(at: 1, status: .running)
        let recent = try await fixture.finishedRun(at: 100)

        let result = try await fixture.runs.prune(olderThan: instant(50), maxBytes: .max)
        #expect(result.runsDeleted == 1)
        #expect(result.executionsDeleted == 1)
        #expect(try await fixture.runs.runs().map(\.id) == [recent.id, hung.id])
        #expect(try await result.remainingPayloadBytes == (fixture.runs.payloadBytes()))
    }

    @Test("prune deletes the oldest runs until payloads fit in maxBytes (PRD §9.1)")
    func pruneBySize() async throws {
        let fixture = try await RunFixture.make()
        let payload: JSONValue = ["text": .string(String(repeating: "x", count: 90))] // 101 bytes of JSON
        var runs: [Run] = []
        for index in 0 ..< 4 {
            try await runs.append(fixture.finishedRun(at: Double(index), payload: payload))
        }
        let perRun = 2 * payload.description.utf8.count // input + output
        #expect(try await fixture.runs.payloadBytes() == 4 * perRun)

        let result = try await fixture.runs.prune(olderThan: instant(-1), maxBytes: 2 * perRun + 1)
        #expect(result.runsDeleted == 2)
        #expect(result.executionsDeleted == 2)
        #expect(result.remainingPayloadBytes == 2 * perRun)
        #expect(try await fixture.runs.runs().map(\.id) == [runs[3].id, runs[2].id])

        let unchanged = try await fixture.runs.prune(olderThan: instant(-1), maxBytes: 2 * perRun)
        #expect(unchanged.runsDeleted == 0)
    }

    @Test("applyRetention reads retention.days and retention.max_bytes from settings")
    func retentionFromSettings() async throws {
        let fixture = try await RunFixture.make()
        _ = try await fixture.finishedRun(at: 0)
        let recent = try await fixture.finishedRun(at: 5 * 86400)
        try await fixture.runs.database.setSetting(SettingsKey.retentionDays, to: 3)
        let result = try await fixture.runs.applyRetention(now: instant(6 * 86400))
        #expect(result.runsDeleted == 1)
        #expect(try await fixture.runs.runs().map(\.id) == [recent.id])
    }
}

@Suite("StoreTimestamp")
struct StoreTimestampTests {
    @Test("formats UTC with milliseconds and a Z, rounding to the nearest millisecond")
    func format() {
        #expect(StoreTimestamp.string(from: instant()) == "2026-09-30T00:00:00.000Z")
        #expect(StoreTimestamp.string(from: instant(0.001)) == "2026-09-30T00:00:00.001Z")
        #expect(StoreTimestamp.string(from: instant(61.25)) == "2026-09-30T00:01:01.250Z")
        #expect(StoreTimestamp.string(from: Date(timeIntervalSince1970: 1_790_726_400.0004)) ==
            "2026-09-30T00:00:00.000Z")
        #expect(StoreTimestamp.string(from: Date(timeIntervalSince1970: -0.5)) == "1969-12-31T23:59:59.500Z")
    }

    @Test("parses back to the normalized date, with or without a fraction")
    func parse() {
        let date = Date(timeIntervalSince1970: 1_790_726_400.123_456)
        #expect(StoreTimestamp.date(from: StoreTimestamp.string(from: date)) == StoreTimestamp.normalized(date))
        #expect(StoreTimestamp.date(from: "2026-09-30T00:00:00Z") == instant())
        #expect(StoreTimestamp.date(from: "yesterday") == nil)
    }
}

@Suite("RunRepository paging")
struct RunRepositoryPagingTests {
    private func fixture() async throws -> RunFixture {
        try await RunFixture.make()
    }

    @Test("a cursor never skips or repeats runs that share a millisecond")
    func cursorPagesSameMillisecond() async throws {
        let fixture = try await fixture()
        var expected: [RunID] = []
        for start in [10.0, 10, 10, 10, 10, 20, 5] {
            try await expected.append(fixture.finishedRun(at: start).id)
        }
        var seen: [RunID] = []
        var cursor: RunCursor?
        while true {
            let page = try await fixture.runs.runs(cursor: cursor, limit: 2)
            guard let last = page.last else { break }
            seen += page.map(\.id)
            cursor = RunCursor(run: last)
        }
        #expect(seen.count == 7)
        #expect(Set(seen) == Set(expected))
        let all = try await fixture.runs.runs(limit: 50).map(\.id)
        #expect(seen == all)
    }

    @Test("statuses is an IN filter; nil and empty mean every status")
    func multiStatus() async throws {
        let fixture = try await fixture()
        try await fixture.finishedRun(at: 1, status: .succeeded)
        try await fixture.finishedRun(at: 2, status: .failed)
        try await fixture.finishedRun(at: 3, status: .aborted)
        let two = try await fixture.runs.runs(statuses: [.succeeded, .failed])
        #expect(Set(two.map(\.status)) == [.succeeded, .failed])
        #expect(try await fixture.runs.runs(statuses: []).count == 3)
        #expect(try await fixture.runs.runs(statuses: nil).count == 3)
    }

    @Test("after is inclusive, before is exclusive")
    func bounds() async throws {
        let fixture = try await fixture()
        for start in [1.0, 2, 3, 4] {
            try await fixture.finishedRun(at: start)
        }
        let window = try await fixture.runs.runs(after: instant(2), before: instant(4))
        #expect(window.map(\.startedAt) == [instant(3), instant(2)])
    }

    @Test("the single-status wrapper behaves as before")
    func wrapperUnchanged() async throws {
        let fixture = try await fixture()
        try await fixture.finishedRun(at: 1, status: .failed)
        try await fixture.finishedRun(at: 2, status: .succeeded)
        try await fixture.finishedRun(at: 3, status: .failed)
        let failed = try await fixture.runs.runs(status: .failed, before: instant(3))
        #expect(failed.map(\.startedAt) == [instant(1)])
        #expect(try await fixture.runs.runs(actionType: .deviceEvent, limit: 2).count == 2)
    }
}
