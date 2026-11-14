// PanelBucketLadderTests — coarser buckets instead of a truncated chart (D-119 note 2026-11-14): a statement that
// names `:bucket_seconds` and comes back truncated climbs the ladder (at most three rungs above the span's own)
// inside one refresh's 2 s budget; the rung that worked is reused by later refreshes and forgotten when the range,
// the SQL or the options change; a statement without `:bucket_seconds` runs once; the footer and the editor preview
// name the bucket.

import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

/// Answers truncated while the bound bucket is at most `truncatedThrough`, and records every call; a call can
/// advance the test clock to stand for a slow query, or throw past the deadline it was given.
actor BucketScriptedQuery {
    struct Call: Equatable {
        var sql: String
        var bucket: Int
        var deadline: Duration
    }

    private(set) var calls: [Call] = []
    private let truncatedThrough: Int
    private let clock: PanelTestClock?
    private let cost: Duration

    init(truncatedThrough: Int, clock: PanelTestClock? = nil, cost: Duration = .zero) {
        self.truncatedThrough = truncatedThrough
        self.clock = clock
        self.cost = cost
    }

    func run(_ panel: Panel, _ parameters: PanelQueryParameters, _ deadline: Duration) throws -> QueryResult {
        calls.append(Call(sql: panel.sql, bucket: parameters.bucketSeconds, deadline: deadline))
        clock?.advance(by: cost)
        if cost > deadline {
            throw QueryError(kind: .timedOut(deadline), message: "slow")
        }
        let usesBucket = panel.sql.contains(":bucket_seconds")
        let names: Set<String> = usesBucket ? [":from", ":to", ":bucket_seconds"] : [":from", ":to"]
        return QueryResult(
            columns: [.init(name: "v", type: .number)], rows: [[.number(Double(parameters.bucketSeconds))]],
            isTruncated: parameters.bucketSeconds <= truncatedThrough, duration: .zero, parameterNames: names
        )
    }

    var buckets: [Int] {
        calls.map(\.bucket)
    }

    func reset() {
        calls = []
    }
}

@Suite("Coarser buckets for a truncated chart")
@MainActor
struct PanelBucketLadderTests {
    nonisolated static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let bucketed = "SELECT bucket FROM t WHERE at BETWEEN :from AND :to GROUP BY at / :bucket_seconds"

    nonisolated static func query(_ script: BucketScriptedQuery) -> PanelRunner.Query {
        { panel, parameters, deadline in try await script.run(panel, parameters, deadline) }
    }

    private func panel(_ sql: String = Self.bucketed, options: PanelOptions = .line(LineOptions())) -> Panel {
        Panel(title: "p", frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: options, sql: sql)
    }

    private func runner(_ script: BucketScriptedQuery, clock: PanelTestClock = PanelTestClock()) -> PanelRunner {
        PanelRunner(query: Self.query(script), signals: nil, clock: clock, now: { Self.t0 })
    }

    private func isTruncated(_ state: PanelState) -> Bool? {
        if case let .loaded(_, _, truncated) = state {
            truncated
        } else {
            nil
        }
    }

    @Test("a truncated result climbs one rung at a time and keeps the first that is not truncated")
    func climbs() async throws {
        let script = BucketScriptedQuery(truncatedThrough: 1800)
        let runner = runner(script)
        let one = panel()
        runner.start(panels: [one])
        try await UITest.waitUntil("loaded") { isTruncated(runner.state(for: one.id)) != nil }
        #expect(await script.buckets == [300, 1800, 7200], "Last 24h starts at 5 min and lands on 2 h")
        #expect(isTruncated(runner.state(for: one.id)) == false)
        #expect(runner.coarserBucket(for: one.id) == 7200)
        #expect(runner.rememberedBucket(for: one.id) == 7200)
        #expect(runner.result(for: one.id)?.rows == [[7200]])
        runner.stop()
    }

    @Test("the rung that worked is reused by the next refresh and forgotten when the range changes")
    func remembersAndResetsOnRange() async throws {
        let script = BucketScriptedQuery(truncatedThrough: 1800)
        let runner = runner(script)
        let one = panel()
        runner.start(panels: [one])
        try await UITest.waitUntil("first refresh") { await script.calls.count == 3 && !runner.isRunning(one.id) }
        await script.reset()

        runner.refresh(one.id)
        try await UITest.waitUntil("second refresh") { await script.calls.count == 1 && !runner.isRunning(one.id) }
        #expect(await script.buckets == [7200], "only the first refresh pays for the extra queries")

        await script.reset()
        runner.setTimeRange(.preset(.last7Days))
        #expect(runner.rememberedBucket(for: one.id) == nil)
        try await UITest.waitUntil("refresh on the new range") {
            await script.calls.count == 2 && !runner.isRunning(one.id)
        }
        #expect(await script.buckets == [1800, 7200], "the new span's own rung first")
        #expect(runner.coarserBucket(for: one.id) == 7200)
        runner.stop()
    }

    @Test("a changed SQL or changed options forget the rung")
    func resetsOnSQLAndOptions() async throws {
        let script = BucketScriptedQuery(truncatedThrough: 300)
        let runner = runner(script)
        var one = panel()
        runner.start(panels: [one])
        try await UITest
            .waitUntil("first refresh") { !runner.isRunning(one.id) && runner.coarserBucket(for: one.id) != nil }
        #expect(runner.rememberedBucket(for: one.id) == 1800)

        one.options = .line(LineOptions(x: "bucket"))
        runner.update(panels: [one])
        #expect(runner.rememberedBucket(for: one.id) == nil, "options alone reshape and forget the rung")
        runner.refresh(one.id)
        try await UITest.waitUntil("refreshed") { runner.rememberedBucket(for: one.id) == 1800 }

        await script.reset()
        one.sql = Self.bucketed + " "
        runner.update(panels: [one])
        try await UITest.waitUntil("re-run of the new SQL") {
            await script.calls.count == 2 && !runner.isRunning(one.id)
        }
        #expect(await script.buckets == [300, 1800])
        runner.stop()
    }

    @Test("at most three rungs above the span's own; the last result is kept, still truncated")
    func rungLimit() async throws {
        let script = BucketScriptedQuery(truncatedThrough: .max)
        let runner = runner(script)
        let one = panel()
        runner.start(panels: [one])
        try await UITest.waitUntil("loaded") { isTruncated(runner.state(for: one.id)) != nil }
        #expect(await script.buckets == [300, 1800, 7200, 21600])
        #expect(isTruncated(runner.state(for: one.id)) == true)
        #expect(runner.coarserBucket(for: one.id) == 21600)
        runner.stop()
    }

    @Test("the ladder stops at the top rung")
    func topOfLadder() async throws {
        let script = BucketScriptedQuery(truncatedThrough: .max)
        let parameters = PanelQueryParameters(from: Self.t0, to: Self.t0, bucketSeconds: 21600)
        let run = try await PanelBucketLadder.run(
            panel(), parameters: parameters, budget: .seconds(2), clock: PanelTestClock(), query: Self.query(script)
        )
        #expect(await script.buckets == [21600, 86400])
        #expect(run.coarserBucket == 86400)
    }

    @Test("a statement without :bucket_seconds is never re-run and keeps Truncated")
    func noBucketParameter() async throws {
        let script = BucketScriptedQuery(truncatedThrough: .max)
        let runner = runner(script)
        let plain = panel("SELECT v FROM t WHERE at BETWEEN :from AND :to")
        runner.start(panels: [plain])
        try await UITest.waitUntil("loaded") { isTruncated(runner.state(for: plain.id)) != nil }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await script.buckets == [300])
        #expect(isTruncated(runner.state(for: plain.id)) == true)
        #expect(runner.coarserBucket(for: plain.id) == nil)
        #expect(runner.rememberedBucket(for: plain.id) == nil)
        runner.stop()
    }

    @Test("re-runs share the 2 s budget: each query gets what is left, and none starts once it is spent")
    func budget() async throws {
        let clock = PanelTestClock()
        let script = BucketScriptedQuery(truncatedThrough: .max, clock: clock, cost: .milliseconds(800))
        let parameters = PanelQueryParameters(from: Self.t0, to: Self.t0, bucketSeconds: 300)
        let run = try await PanelBucketLadder.run(
            panel(), parameters: parameters, budget: .seconds(2), clock: clock, query: Self.query(script)
        )
        let calls = await script.calls
        #expect(calls.map(\.deadline) == [.seconds(2), .milliseconds(1200), .milliseconds(400)])
        #expect(calls.map(\.bucket) == [300, 1800, 7200])
        #expect(run.bucketSeconds == 1800, "the third query ran past what was left; the last answer is kept")
        #expect(run.result.isTruncated)
    }

    @Test("a first query that fails is the panel's failure")
    func firstFailure() async throws {
        let clock = PanelTestClock()
        let script = BucketScriptedQuery(truncatedThrough: .max, clock: clock, cost: .seconds(3))
        let parameters = PanelQueryParameters(from: Self.t0, to: Self.t0, bucketSeconds: 300)
        await #expect(throws: QueryError.self) {
            try await PanelBucketLadder.run(
                panel(), parameters: parameters, budget: .seconds(2), clock: clock, query: Self.query(script)
            )
        }
    }

    @Test("the footer names the rung", arguments: [
        (60, "1-min buckets"), (300, "5-min buckets"), (1800, "30-min buckets"), (7200, "2-h buckets"),
        (21600, "6-h buckets"), (86400, "1-day buckets"),
    ])
    func labels(seconds: Int, text: String) {
        #expect(TimeBucket.label(seconds) == text)
    }

    @Test("ladder steps and ceilings")
    func ladder() {
        #expect(TimeBucket.ladder == [60, 300, 1800, 7200, 21600, 86400])
        #expect(TimeBucket.coarser(than: 60) == 300)
        #expect(TimeBucket.coarser(than: 86400) == nil)
        #expect(TimeBucket.coarser(than: 42) == nil)
        #expect(TimeBucket.ceiling(from: 60) == 7200)
        #expect(TimeBucket.ceiling(from: 7200) == 86400)
        #expect(TimeBucket.ceiling(from: 42) == 42)
    }

    @Test("the note shows only for a bucketed statement on a coarser rung")
    func note() {
        let bucketed = QueryResult(
            columns: [], rows: [], isTruncated: false, duration: .zero, parameterNames: [":bucket_seconds"]
        )
        let plain = QueryResult(columns: [], rows: [], isTruncated: false, duration: .zero)
        #expect(PanelQueryRun(result: bucketed, bucketSeconds: 1800, defaultBucketSeconds: 300).bucketNote
            == "30-min buckets")
        #expect(PanelQueryRun(result: bucketed, bucketSeconds: 300, defaultBucketSeconds: 300).bucketNote == nil)
        #expect(PanelQueryRun(result: plain, bucketSeconds: 1800, defaultBucketSeconds: 300).bucketNote == nil)
    }

    @Test("the editor preview climbs like the card and shows the same line")
    func editorPreview() async {
        let script = BucketScriptedQuery(truncatedThrough: 300)
        let preview = DashboardModel.previewQuery(
            Self.query(script), range: .preset(.last24Hours), now: { Self.t0 }, clock: PanelTestClock()
        )
        let editor = PanelEditorModel(panel: panel(), columns: 12, preview: preview)
        await editor.runPreview()
        #expect(editor.previewBucketNote == "30-min buckets")
        #expect(editor.previewState.result?.isTruncated == false)
        editor.sql = "SELECT 1 FROM t WHERE at BETWEEN :from AND :to"
        await editor.runPreview()
        #expect(editor.previewBucketNote == nil)
    }
}
