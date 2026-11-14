// PanelPreviewTests — the editor preview draws the chosen visualization through the card's own state (D-66, note
// 2026-11-14): the Chart · Rows choice, routing per visualization, card-identical states, and no re-run when the
// visualization or an option changes. The hosted half is in `PanelPreviewHostedTests.swift`.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Synchronization
import Testing

@MainActor
@Suite("Panel editor preview")
struct PanelPreviewTests {
    nonisolated static let result = QueryResult(
        columns: [.init(name: "bucket", type: .datetime), .init(name: "humidity", type: .number)],
        rows: [["2026-11-14 08:00:00", 41], ["2026-11-14 09:00:00", 44], ["2026-11-14 10:00:00", 43]],
        isTruncated: false, duration: .milliseconds(3)
    )

    nonisolated static let empty = QueryResult(
        columns: result.columns, rows: [], isTruncated: false, duration: .milliseconds(1)
    )

    static func panel(_ visualization: Visualization) -> Panel {
        Panel(
            title: "Humidity", frame: GridFrame(x: 0, y: 0, width: 6, height: 4), visualization: visualization,
            sql: "SELECT bucket, humidity FROM t"
        )
    }

    /// A model whose query answers `answer`.
    static func model(
        _ visualization: Visualization = .line,
        answer: @escaping @Sendable () throws -> QueryResult = { PanelPreviewTests.result }
    ) -> PanelEditorModel {
        PanelEditorModel(panel: panel(visualization), columns: 12) { _ in try answer() }
    }

    /// The visualization kind the card body draws for `content`.
    static func kind(_ content: PanelPreviewContent) -> String {
        guard case let .body(.loaded(data, _, _)) = content else { return "other" }
        return switch data.content {
        case .stat: "stat"
        case .table: "table"
        case .bar: "bar"
        case .line: "line"
        case .problem: "problem"
        }
    }

    // MARK: Chart · Rows

    @Test("the preview starts on the visualization; Rows shows the raw result, Chart the body again")
    func modeDefaultAndSwitch() async {
        let model = Self.model()
        #expect(model.previewMode == .visualization)
        await model.runPreview()
        #expect(Self.kind(model.previewContent) == "line")
        model.previewMode = .rows
        #expect(model.previewContent == .rows(Self.result))
        model.previewMode = .visualization
        #expect(Self.kind(model.previewContent) == "line")
    }

    @Test("the control reads Chart · Rows for every visualization")
    func modeTitles() {
        #expect(PanelPreviewMode.allCases.map(\.title) == ["Chart", "Rows"])
    }

    @Test("Rows without a result falls back to the card state")
    func rowsWithoutResult() {
        let model = Self.model()
        model.previewMode = .rows
        #expect(model.previewContent == .body(.idle))
    }

    @Test("the mode survives a visualization change and a re-run")
    func modeKept() async {
        let model = Self.model()
        await model.runPreview()
        model.previewMode = .rows
        model.setVisualization(.bar)
        await model.runPreview()
        #expect(model.previewMode == .rows)
    }

    // MARK: Routing per visualization

    @Test("each visualization draws its own body over the same result", arguments: [
        (Visualization.stat, "stat"), (.table, "table"), (.bar, "bar"), (.line, "line"),
    ])
    func routing(_ visualization: Visualization, expected: String) async {
        let model = Self.model(visualization)
        await model.runPreview()
        #expect(Self.kind(model.previewContent) == expected)
    }

    @Test("the preview body is exactly what the card computes for the draft's options")
    func sameAsCard() async {
        let model = Self.model(.line)
        await model.runPreview()
        model.toggleSeries("humidity")
        model.toggleSeries("humidity")
        guard case let .body(.loaded(data, _, isTruncated)) = model.previewContent else {
            Issue.record("not loaded")
            return
        }
        #expect(data == PanelData.make(Self.result, options: model.panel.options))
        #expect(!isTruncated)
    }

    @Test("switching the visualization or an option redraws without running the query again")
    func noRerun() async {
        let runs = Mutex(0)
        let model = PanelEditorModel(panel: Self.panel(.line), columns: 12) { _ in
            runs.withLock { $0 += 1 }
            return PanelPreviewTests.result
        }
        await model.runPreview()
        #expect(runs.withLock { $0 } == 1)
        for visualization in [Visualization.bar, .stat, .table, .line] {
            model.setVisualization(visualization)
            #expect(Self.kind(model.previewContent) == "\(visualization)")
        }
        model.setVisualization(.stat)
        model.statUnit = "%"
        guard case let .body(.loaded(data, _, _)) = model.previewContent, case let .stat(stat) = data.content else {
            Issue.record("not a stat")
            return
        }
        #expect(stat.unit == "%")
        model.previewMode = .rows
        #expect(runs.withLock { $0 } == 1)
        #expect(model.previewRuns == 1)
    }

    // MARK: States, as on the card

    @Test("idle and running read as the card's Not run yet and loading")
    func idleAndRunning() {
        #expect(PanelPreviewState.idle.cardState(options: .table) == .idle)
        #expect(PanelPreviewState.running.cardState(options: .table) == .loading)
        #expect(PanelText.notRun == "Not run yet")
    }

    @Test("an empty result reads No rows, as on the card", arguments: Visualization.allCases)
    func emptyResult(_ visualization: Visualization) async {
        let model = Self.model(visualization) { PanelPreviewTests.empty }
        await model.runPreview()
        guard case let .body(.loaded(data, _, _)) = model.previewContent else {
            Issue.record("not loaded")
            return
        }
        #expect(data.problem == .noRows)
        #expect(data.problem?.description == PanelText.noRows)
    }

    @Test("a failed or timed-out run is the card's state for the same error")
    func failures() async {
        let errors: [QueryError] = [
            QueryError(kind: .sqlite, message: "no such column: foo", offset: 7),
            QueryError(kind: .notReadOnly, message: "Only SELECT is allowed."),
            QueryError(kind: .timedOut(.seconds(2)), message: "Interrupted"),
        ]
        for error in errors {
            let model = Self.model { throw error }
            await model.runPreview()
            #expect(model.previewContent == .body(PanelRunner.state(for: error)))
        }
        #expect(PanelText.timedOut(.seconds(2)) == "Took longer than 2 s")
    }
}
