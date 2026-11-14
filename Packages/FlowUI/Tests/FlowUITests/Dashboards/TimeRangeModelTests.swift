// TimeRangeModelTests — the time range in the dashboard model, document, runner and panel editor (D-119): the stored
// range and its default, the picker saving at once without an undo entry, every panel re-running with the new
// values, the editor preview binding the range, and the Time range row's insert.

import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

/// Records the parameters each panel run was given.
actor ParameterRecorder {
    private(set) var calls: [(sql: String, parameters: PanelQueryParameters)] = []

    func run(_ panel: Panel, _ parameters: PanelQueryParameters) -> QueryResult {
        calls.append((panel.sql, parameters))
        let names: Set<String> = panel.sql.contains(":from") ? [":from", ":to"] : []
        return QueryResult(
            columns: [.init(name: "v", type: .number)], rows: [[1]], isTruncated: false, duration: .zero,
            parameterNames: names
        )
    }

    var count: Int {
        calls.count
    }
}

@Suite("Dashboard time range model")
@MainActor
struct TimeRangeModelTests {
    nonisolated static let t0 = Date(timeIntervalSince1970: 1_790_791_200)

    /// Built nonisolated: a closure formed in this main-actor suite would assert when the runner calls it off the
    /// main actor.
    nonisolated static func query(_ recorder: ParameterRecorder) -> PanelRunner.Query {
        { panel, parameters, _ in await recorder.run(panel, parameters) }
    }

    static func panel(_ sql: String) -> Panel {
        Panel(title: sql, frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: .stat(StatOptions()), sql: sql)
    }

    private func model(
        _ dashboard: Dashboard, recorder: ParameterRecorder, store: InMemoryDashboardStore? = nil
    ) -> (DashboardModel, InMemoryDashboardStore) {
        let store = store ?? InMemoryDashboardStore(dashboards: [dashboard])
        let query = Self.query(recorder)
        let runner = PanelRunner(query: query, signals: nil, clock: PanelTestClock(), now: { Self.t0 })
        let model = DashboardModel(
            store: store, panelQuery: query, runner: runner, autosaveDelay: nil, now: { Self.t0 }
        )
        return (model, store)
    }

    @Test("a dashboard without a stored range shows Last 24 h and its panels bind it")
    func defaultRange() async throws {
        let recorder = ParameterRecorder()
        let dashboard = Dashboard(slug: "climate", name: "Climate", panels: [Self.panel("SELECT :from")])
        let (model, _) = model(dashboard, recorder: recorder)
        await model.activate(slug: "climate")
        #expect(model.timeRange == .preset(.last24Hours))
        try await UITest.waitUntil("first run") { await recorder.count == 1 }
        let parameters = try #require(await recorder.calls.first?.parameters)
        #expect(parameters == PanelQueryParameters(
            from: Self.t0.addingTimeInterval(-86400),
            to: Self.t0,
            bucketSeconds: 300
        ))
        model.deactivate()
    }

    @Test("a stored range is read back; an unreadable one falls back to the default")
    func storedRange() async {
        let recorder = ParameterRecorder()
        let stored = Dashboard(slug: "week", name: "Week", timeRange: .object(["preset": .string("7d")]))
        let (model, _) = model(stored, recorder: recorder)
        await model.open(slug: "week")
        #expect(model.timeRange == .preset(.last7Days))
        #expect(model.runner.timeRange == .preset(.last7Days))

        let odd = Dashboard(slug: "odd", name: "Odd", timeRange: .object(["from": .string("now-7d")]))
        let (other, _) = self.model(odd, recorder: recorder)
        await other.open(slug: "odd")
        #expect(other.timeRange == .defaultRange)
    }

    @Test("picking a range saves at once, adds no undo entry and re-runs every panel with the new values")
    func pick() async throws {
        let recorder = ParameterRecorder()
        let dashboard = Dashboard(
            slug: "climate", name: "Climate", panels: [Self.panel("SELECT :from"), Self.panel("SELECT 1")]
        )
        let (model, store) = model(dashboard, recorder: recorder)
        await model.activate(slug: "climate")
        try await UITest.waitUntil("first runs") { await recorder.count == 2 }
        let document = try #require(model.document)
        #expect(!document.isEditingLayout)

        model.setTimeRange(.preset(.lastHour))
        #expect(model.timeRange == .preset(.lastHour))
        #expect(!document.canUndo)
        try await UITest.waitUntil("re-ran both") { await recorder.count == 4 }
        let latest = await recorder.calls.suffix(2).map(\.parameters)
        #expect(latest.allSatisfy {
            $0 == PanelQueryParameters(from: Self.t0.addingTimeInterval(-3600), to: Self.t0, bucketSeconds: 60)
        })
        try await UITest.waitUntil("saved") { document.saveCount == 1 }
        let saved = try #require(try await store.load(slug: "climate"))
        #expect(saved.timeRange == .object(["preset": .string("1h")]))

        // An undo of a later panel edit leaves the range alone.
        document.addNewPanel()
        document.undo()
        #expect(model.timeRange == .preset(.lastHour))
        model.deactivate()
    }

    @Test("a custom range is stored as StoreTimestamp text and bound as fixed instants")
    func customPick() async throws {
        let recorder = ParameterRecorder()
        let dashboard = Dashboard(slug: "climate", name: "Climate", panels: [Self.panel("SELECT :from")])
        let (model, store) = model(dashboard, recorder: recorder)
        await model.activate(slug: "climate")
        try await UITest.waitUntil("first run") { await recorder.count == 1 }
        let from = Self.t0.addingTimeInterval(-10 * 86400)
        let range = try #require(DashboardTimeRange.custom(between: from, and: Self.t0))
        model.setTimeRange(range)
        try await UITest.waitUntil("re-ran") { await recorder.count == 2 }
        #expect(await recorder.calls.last?.parameters == PanelQueryParameters(
            from: from,
            to: Self.t0,
            bucketSeconds: 7200
        ))
        try await UITest.waitUntil("saved") { model.document?.saveCount == 1 }
        let saved = try #require(try await store.load(slug: "climate"))
        #expect(saved.timeRange == .object([
            "from": .string("2026-09-20T18:00:00.000Z"), "to": .string("2026-09-30T18:00:00.000Z"),
        ]))
        model.deactivate()
    }

    @Test("the card's marker follows the last result: shown for a panel without :from / :to, not for one with")
    func cardMarker() async throws {
        let recorder = ParameterRecorder()
        let follows = Self.panel("SELECT :from")
        let ignores = Self.panel("SELECT 1")
        let dashboard = Dashboard(slug: "climate", name: "Climate", panels: [follows, ignores])
        let (model, _) = model(dashboard, recorder: recorder)
        #expect(!TimeRangeMarker.shows(for: model.runner.result(for: ignores.id)))
        await model.activate(slug: "climate")
        try await UITest
            .waitUntil("loaded") { await recorder.count == 2 && model.runner.result(for: ignores.id) != nil }
        #expect(!TimeRangeMarker.shows(for: model.runner.result(for: follows.id)))
        #expect(TimeRangeMarker.shows(for: model.runner.result(for: ignores.id)))
        model.deactivate()
    }

    @Test("the editor preview binds the dashboard's range and shows the marker for a query without it")
    func editorPreview() async {
        let recorder = ParameterRecorder()
        let stored = Dashboard(slug: "week", name: "Week", timeRange: .object(["preset": .string("7d")]))
        let (model, _) = model(stored, recorder: recorder)
        await model.open(slug: "week")
        let editor = PanelEditorModel(panel: Self.panel("SELECT 1"), columns: 12, preview: model.previewQuery)
        await editor.runPreview()
        #expect(editor.previewShowsNoTimeRange)
        #expect(await recorder.calls.last?.parameters.from == Self.t0.addingTimeInterval(-7 * 86400))
        editor.sqlCaret = ("SELECT 1" as NSString).length
        editor.sql = "SELECT 1 FROM t WHERE"
        editor.sqlCaret = nil
        editor.insertTimeRange()
        #expect(editor.sql == "SELECT 1 FROM t WHERE created_at BETWEEN :from AND :to")
        #expect(!editor.canInsertTimeRange)
        await editor.runPreview()
        #expect(!editor.previewShowsNoTimeRange)
    }

    @Test("the Time range row places the typed column, else the preview's timestamp column")
    func editorInsert() async {
        let result = QueryResult(
            columns: [.init(name: "room", type: .text), .init(name: "observed_at", type: .datetime)],
            rows: [], isTruncated: false, duration: .zero
        )
        let editor = PanelEditorModel(panel: Self.panel("SELECT room FROM t WHERE GROUP BY room"), columns: 12) { _ in
            result
        }
        #expect(editor.defaultTimeRangeColumn == "created_at")
        await editor.runPreview()
        #expect(editor.timeRangeColumnChoices == ["observed_at", "room"])
        #expect(editor.effectiveTimeRangeColumn == "observed_at")
        editor.sqlCaret = 0
        editor.insertTimeRange()
        #expect(editor.sql == "SELECT room FROM t WHERE observed_at BETWEEN :from AND :to GROUP BY room")
        #expect(editor.sqlCaret == ("SELECT room FROM t WHERE observed_at BETWEEN :from AND :to" as NSString).length)
        editor.insertTimeRange()
        #expect(editor.sql == "SELECT room FROM t WHERE observed_at BETWEEN :from AND :to GROUP BY room")
        editor.sql = "SELECT 1"
        #expect(editor.timeRangePlacement == .extendedWhere)
        editor.timeRangeColumn = "updated_at"
        editor.insertTimeRange()
        #expect(editor.sql == "SELECT 1 updated_at BETWEEN :from AND :to")
        #expect(editor.timeRangePlacement == .atCaret)
    }

    @Test("runPanel is the one panel query path: refuses while stopped, binds the range on the runtime's tables")
    func runPanelOnRuntime() async throws {
        let runtime = UITest.runtime()
        let parameters = DashboardTimeRange.preset(.lastHour).parameters(now: Self.t0)
        await #expect(throws: AppRuntimeError.notRunning) {
            try await PanelRunner.runPanel(Self.panel("SELECT 1"), parameters, runtime: runtime)
        }
        await runtime.start()
        let result = try await PanelRunner.runPanel(
            Self.panel("SELECT :from AS f, :bucket_seconds AS b"), parameters, runtime: runtime
        )
        #expect(result.rows == [["2026-09-30T17:00:00.000Z", 60]])
        #expect(result.usesTimeRange)
        await #expect(throws: QueryError.self) {
            try await PanelRunner.runPanel(Self.panel("SELECT :since"), parameters, runtime: runtime)
        }
        await runtime.stop()
    }
}
