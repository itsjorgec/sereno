import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@MainActor
@Suite("Panel editor model")
struct PanelEditorModelTests {
    nonisolated static let frame = GridFrame(x: 0, y: 0, width: 4, height: 3)

    static func panel(
        _ visualization: Visualization = .stat, sql: String = "SELECT 1", refresh: Int? = 60
    ) -> Panel {
        Panel(title: "T", frame: frame, visualization: visualization, sql: sql, refreshSeconds: refresh)
    }

    nonisolated static func result(
        _ columns: [(String, ColumnType)], truncated: Bool = false
    ) -> QueryResult {
        QueryResult(
            columns: columns.map { .init(name: $0.0, type: $0.1) }, rows: [], isTruncated: truncated,
            duration: .milliseconds(1)
        )
    }

    nonisolated static let mixed = result([
        ("id", .boolean),
        ("device", .text),
        ("at", .datetime),
        ("n", .number),
        ("m", .number),
    ])

    static func model(
        _ panel: Panel = panel(), preview: @escaping @Sendable (Panel) async throws -> QueryResult = { _ in
            PanelEditorModelTests.mixed
        }
    ) -> PanelEditorModel {
        PanelEditorModel(panel: panel, columns: 12, preview: preview)
    }

    // MARK: Draft edits

    @Test("title, SQL and refresh edit the draft only")
    func draftEdits() {
        let original = Self.panel()
        let model = Self.model(original)
        model.title = "Door opens"
        model.sql = "SELECT 2"
        model.refreshSeconds = nil
        #expect(model.panel.title == "Door opens")
        #expect(model.panel.sql == "SELECT 2")
        #expect(model.panel.refreshSeconds == nil)
        #expect(model.panel.id == original.id)
        #expect(model.panel.frame == original.frame)
    }

    @Test("stat unit and decimals edit stat options; empty unit is nil; decimals clamp to 0...4")
    func statOptions() {
        let model = Self.model()
        model.statUnit = "%"
        model.statDecimals = 9
        #expect(model.panel.options == .stat(StatOptions(unit: "%", decimals: 4)))
        model.statDecimals = -3
        #expect(model.statDecimals == 0)
        model.statUnit = ""
        model.statDecimals = nil
        #expect(model.panel.options == .stat(StatOptions()))
    }

    @Test("option setters of another visualization do nothing")
    func foreignSettersIgnored() {
        let model = Self.model(Self.panel(.table))
        model.statUnit = "x"
        model.barX = "a"
        model.lineX = "b"
        model.toggleSeries("c")
        #expect(model.panel.options == .table)
    }

    // MARK: Visualization switch

    @Test("switching visualization resets options and keeps title and SQL")
    func switchResets() {
        var start = Self.panel(.bar, sql: "SELECT a, b FROM t")
        start.options = .bar(BarOptions(x: "a", y: "b"))
        let model = Self.model(start)
        model.setVisualization(.line)
        #expect(model.panel.options == .line(LineOptions()))
        #expect(model.title == "T")
        #expect(model.sql == "SELECT a, b FROM t")
    }

    @Test("choosing the current visualization keeps its options")
    func sameVisualizationKeeps() {
        var start = Self.panel(.bar)
        start.options = .bar(BarOptions(x: "a", y: "b"))
        let model = Self.model(start)
        model.setVisualization(.bar)
        #expect(model.panel.options == .bar(BarOptions(x: "a", y: "b")))
    }

    // MARK: Preview states

    @Test("a successful preview shows the result")
    func previewSuccess() async {
        let model = Self.model()
        #expect(model.previewState == .idle)
        await model.runPreview()
        #expect(model.previewState == .result(Self.mixed))
    }

    @Test("the preview closure receives the draft")
    func previewGetsDraft() async {
        let seen = LockedBox<String>("")
        let model = Self.model { panel in
            seen.value = panel.sql
            return Self.mixed
        }
        model.sql = "SELECT 42"
        await model.runPreview()
        #expect(seen.value == "SELECT 42")
    }

    @Test("a truncated result keeps its flag")
    func previewTruncated() async {
        let truncated = Self.result([("n", .number)], truncated: true)
        let model = Self.model { _ in truncated }
        await model.runPreview()
        #expect(model.previewState.result?.isTruncated == true)
    }

    @Test("a SQLite error shows its message with line and column")
    func previewError() async {
        let model = Self.model(Self.panel(sql: "SELECT\n  bogus FROM t")) { _ in
            throw QueryError(kind: .sqlite, message: "no such column: bogus", offset: 9)
        }
        await model.runPreview()
        #expect(model.previewState == .failed(message: "no such column: bogus (line 2, column 3)"))
        #expect(model.previewState.isFailure)
    }

    @Test("an error without an offset shows the bare message; foreign errors use their description")
    func previewErrorVariants() async {
        let bare = Self.model { _ in throw QueryError(kind: .notReadOnly, message: "Only SELECT is allowed.") }
        await bare.runPreview()
        #expect(bare.previewState == .failed(message: "Only SELECT is allowed."))

        struct Boom: LocalizedError { var errorDescription: String? {
            "boom"
        } }
        let other = Self.model { _ in throw Boom() }
        await other.runPreview()
        #expect(other.previewState == .failed(message: "boom"))
    }

    @Test("a deadline error becomes the timeout state")
    func previewTimeout() async {
        let model = Self.model { _ in
            throw QueryError(kind: .timedOut(.seconds(2)), message: "Interrupted")
        }
        await model.runPreview()
        #expect(model.previewState == .timedOut)
        #expect(PanelEditorModel.timeoutText == "Took longer than 2 s")
    }

    @Test("a blank query does not run and returns to idle")
    func blankSQL() async {
        let calls = LockedBox<Int>(0)
        let model = Self.model(Self.panel(sql: "  \n ")) { _ in
            calls.value += 1
            return Self.mixed
        }
        #expect(!model.canPreview)
        await model.runPreview()
        #expect(model.previewState == .idle)
        #expect(calls.value == 0)
    }

    @Test("errorText ignores an offset outside the SQL")
    func offsetOutOfRange() {
        let error = QueryError(kind: .sqlite, message: "bad", offset: 99)
        #expect(PanelEditorModel.errorText(error, sql: "SELECT") == "bad")
    }

    // MARK: Inferred options

    @Test("bar defaults: first text or date column is x, first number column is y")
    func barInference() async {
        let model = Self.model(Self.panel(.bar))
        await model.runPreview()
        #expect(model.panel.options == .bar(BarOptions(x: "device", y: "n")))
    }

    @Test("a date column first becomes x")
    func dateFirst() async {
        let result = Self.result([("at", .datetime), ("device", .text), ("v", .number)])
        let model = Self.model(Self.panel(.line)) { _ in result }
        await model.runPreview()
        #expect(model.panel.options == .line(LineOptions(x: "at", series: ["v"])))
    }

    @Test("line defaults: every number column is a series")
    func lineInference() async {
        let model = Self.model(Self.panel(.line))
        await model.runPreview()
        #expect(model.panel.options == .line(LineOptions(x: "device", series: ["n", "m"])))
    }

    @Test("a choice that names a result column survives a preview")
    func choiceKept() async {
        var start = Self.panel(.bar)
        start.options = .bar(BarOptions(x: "at", y: "m"))
        let model = Self.model(start)
        await model.runPreview()
        #expect(model.panel.options == .bar(BarOptions(x: "at", y: "m")))
    }

    @Test("a choice that is no longer a result column is replaced")
    func staleChoiceReplaced() async {
        var start = Self.panel(.bar)
        start.options = .bar(BarOptions(x: "gone", y: "also_gone"))
        let model = Self.model(start)
        await model.runPreview()
        #expect(model.panel.options == .bar(BarOptions(x: "device", y: "n")))
    }

    @Test("switching to bar after a preview infers from the shown result")
    func inferOnSwitch() async {
        let model = Self.model(Self.panel(.table))
        await model.runPreview()
        #expect(model.panel.options == .table)
        model.setVisualization(.bar)
        #expect(model.panel.options == .bar(BarOptions(x: "device", y: "n")))
    }

    @Test("stat and table infer nothing; no result infers nothing")
    func noInference() async {
        let stat = Self.model(Self.panel(.stat))
        await stat.runPreview()
        #expect(stat.panel.options == .stat(StatOptions()))
        let bar = Self.model(Self.panel(.bar))
        bar.applyInferredOptions()
        #expect(bar.panel.options == .bar(BarOptions()))
    }

    @Test("columns are grouped by type; booleans are neither category nor number")
    func columnGroups() async {
        let model = Self.model()
        await model.runPreview()
        #expect(model.categoryColumns == ["device", "at"])
        #expect(model.numericColumns == ["n", "m"])
    }

    @Test("series toggle adds in result-column order and removes")
    func seriesToggle() async {
        let model = Self.model(Self.panel(.line))
        await model.runPreview()
        model.toggleSeries("n")
        #expect(model.lineSeries == ["m"])
        model.toggleSeries("n")
        #expect(model.lineSeries == ["n", "m"])
    }

    // MARK: Save gate

    @Test("Save is enabled for a SELECT or WITH")
    func saveEnabled() {
        #expect(Self.model(Self.panel(sql: "SELECT 1")).canSave)
        #expect(Self.model(Self.panel(sql: "-- c\nWITH a AS (SELECT 1) SELECT * FROM a")).canSave)
    }

    @Test("Save is disabled on empty or non-SELECT SQL, with the reason")
    func saveDisabled() {
        let empty = Self.model(Self.panel(sql: " "))
        #expect(!empty.canSave)
        #expect(empty.saveBlocker != nil)
        let write = Self.model(Self.panel(sql: "DELETE FROM user_t"))
        #expect(!write.canSave)
        write.sql = "SELECT 1"
        #expect(write.canSave)
        #expect(write.saveBlocker == nil)
    }

    @Test("Save is disabled below the refresh minimum")
    func saveRefreshTooShort() {
        #expect(!Self.model(Self.panel(refresh: 2)).canSave)
    }

    @Test("an overlap finding never blocks Save")
    func overlapIgnored() {
        let model = Self.model()
        #expect(model.blockingIssues.allSatisfy { $0.code != .overlap })
    }

    // MARK: Refresh presets

    @Test("refresh tags round-trip every preset, Manual is 0")
    func refreshTags() {
        for preset in Panel.refreshPresets {
            #expect(PanelEditorModel.refreshSeconds(forTag: PanelEditorModel.refreshTag(preset)) == preset)
        }
        #expect(PanelEditorModel.refreshTag(nil) == 0)
    }

    @Test("refresh labels")
    func refreshLabels() {
        let labels = Panel.refreshPresets.map(PanelEditorModel.refreshLabel)
        #expect(labels == ["Manual", "5 s", "30 s", "1 min", "5 min", "15 min", "1 h"])
        #expect(PanelEditorModel.refreshLabel(90) == "90 s")
    }

    @Test("a non-preset refresh is offered as an extra choice")
    func refreshExtraChoice() {
        #expect(Self.model(Self.panel(refresh: 60)).refreshChoices == Panel.refreshPresets)
        #expect(Self.model(Self.panel(refresh: nil)).refreshChoices == Panel.refreshPresets)
        #expect(Self.model(Self.panel(refresh: 10)).refreshChoices == Panel.refreshPresets + [10])
    }
}

/// A mutable cell the `@Sendable` preview closure can write; tests touch it from one task at a time.
final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) {
        stored = value
    }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
