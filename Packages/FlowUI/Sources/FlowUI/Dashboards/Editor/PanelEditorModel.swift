// PanelEditorModel — the draft behind the panel editor sheet (D-66, ADR 0031 §1, §3). UIKit-free and
// testable on macOS: the draft panel, the preview state machine (idle, running, result, error, timeout) and the
// card state it draws (D-66: the preview is the card's own body), the Chart · Rows choice, option defaults inferred
// from a result's column types, and the Save gate. It never writes anything;
// the sheet hands the draft back through `onSave`.

import FlowEngine
import FlowStore
import Foundation
import Observation

/// What the Preview row shows.
public enum PanelPreviewState: Sendable, Hashable {
    /// Nothing has run yet, or the SQL is blank.
    case idle
    /// A query is in flight.
    case running
    /// The last run succeeded.
    case result(QueryResult)
    /// SQLite or the read-only guard rejected the query; `offset` is SQLite's UTF-8 byte offset into the SQL, as
    /// the card's ``PanelState/failed(message:offset:)`` carries it.
    case failed(message: String, offset: Int?)
    /// The query ran past the panel deadline.
    case timedOut(Duration)

    /// The result, when the last run succeeded.
    public var result: QueryResult? {
        if case let .result(result) = self {
            result
        } else {
            nil
        }
    }

    /// The card's state for this preview (§14.5), the options shaping a result through ``PanelData/make`` as the
    /// card does. `updatedAt` only fills the case: the preview draws no card footer.
    func cardState(options: PanelOptions, updatedAt: Date = .distantPast) -> PanelState {
        switch self {
        case .idle: .idle
        case .running: .loading
        case let .result(result):
            .loaded(PanelData.make(result, options: options), updatedAt: updatedAt, isTruncated: result.isTruncated)
        case let .failed(message, offset): .failed(message: message, offset: offset)
        case let .timedOut(duration): .timedOut(duration)
        }
    }
}

/// What the Preview row draws under its summary line (D-66 note 2026-11-14): the chosen visualization, or the raw
/// result as a grid. Not stored; each editor sheet starts on ``visualization``.
public enum PanelPreviewMode: String, Sendable, Hashable, CaseIterable {
    case visualization
    case rows

    /// The segment titles: "Chart" for every visualization, Table and Stat included.
    public var title: String {
        switch self {
        case .visualization: "Chart"
        case .rows: "Rows"
        }
    }
}

@MainActor
@Observable
public final class PanelEditorModel {
    /// The draft; every edit lands here and nothing else.
    public private(set) var panel: Panel
    /// The dashboard's column count, for ``Panel/issues(columns:)``.
    public let columns: Int
    /// The state of the Preview row.
    public private(set) var previewState: PanelPreviewState = .idle
    /// Chart · Rows under the preview's summary line; lives for the sheet, never saved.
    public var previewMode: PanelPreviewMode = .visualization
    /// How many times the preview query has been started (tests: a visualization or option change never runs it).
    public private(set) var previewRuns = 0
    /// The SQL text view has focus, so ⌘↩ runs the preview instead of saving.
    public var isEditingSQL = false
    /// The SQL field's caret (UTF-16 offset) as it last reported it; `nil` until the field has had one (D-119).
    public var sqlCaret: Int?
    /// The Time range row's Column field; blank uses ``defaultTimeRangeColumn`` (D-119).
    public var timeRangeColumn = ""
    /// Where the last press of "Use dashboard time range" put the clause; `nil` until one.
    public private(set) var timeRangePlacement: TimeRangePlacement?
    /// "30-min buckets" when the preview climbed to a bucket coarser than the span's own (D-119 note 2026-11-14).
    public private(set) var previewBucketNote: String?

    /// Runs the draft's query the way a card refresh does, coarser buckets included.
    public typealias Preview = @Sendable (Panel) async throws -> PanelQueryRun

    @ObservationIgnored private let preview: Preview
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var shapedPreview: ShapedPreview?

    /// The help line under the SQL editor.
    public static let sqlHelp =
        "One SELECT over your tables and the built-in device events. Results are capped at 1000 rows; add LIMIT "
            + "for fewer."

    /// Disfavoured so a closure literal that only throws picks the plain-result initialiser below.
    @_disfavoredOverload
    public init(panel: Panel, columns: Int, preview: @escaping Preview) {
        self.panel = panel
        self.columns = columns
        self.preview = preview
    }

    /// A preview that answers a plain result (previews and tests): never a coarser bucket.
    public convenience init(
        panel: Panel, columns: Int, preview: @escaping @Sendable (Panel) async throws -> QueryResult
    ) {
        self.init(panel: panel, columns: columns, preview: { draft in
            try await PanelQueryRun(result: preview(draft), bucketSeconds: 0, defaultBucketSeconds: 0)
        })
    }

    // MARK: Draft edits

    public var title: String {
        get { panel.title }
        set { panel.title = newValue }
    }

    public var sql: String {
        get { panel.sql }
        set { panel.sql = newValue }
    }

    public var visualization: Visualization {
        get { panel.visualization }
        set { setVisualization(newValue) }
    }

    /// Switching resets the options to the new visualization's defaults and keeps title and SQL (D-66). When a
    /// preview result is on screen the new options start from its column types.
    public func setVisualization(_ visualization: Visualization) {
        guard visualization != panel.visualization else { return }
        panel.visualization = visualization
        applyInferredOptions()
    }

    public var refreshSeconds: Int? {
        get { panel.refreshSeconds }
        set { panel.refreshSeconds = newValue }
    }

    // MARK: Refresh presets

    /// Popup tag of a refresh value: 0 is Manual (`nil`), otherwise the seconds.
    public static func refreshTag(_ seconds: Int?) -> Int {
        seconds ?? 0
    }

    /// The refresh value of a popup tag.
    public static func refreshSeconds(forTag tag: Int) -> Int? {
        tag <= 0 ? nil : tag
    }

    /// `Manual`, `5 s`, `30 s`, `1 min`, `5 min`, `15 min`, `1 h`; other values print in the largest exact unit.
    public static func refreshLabel(_ seconds: Int?) -> String {
        guard let seconds else { return "Manual" }
        if seconds % 3600 == 0 {
            return "\(seconds / 3600) h"
        }
        if seconds % 60 == 0 {
            return "\(seconds / 60) min"
        }
        return "\(seconds) s"
    }

    /// The popup rows: the presets, plus the panel's current value when it is not one of them.
    public var refreshChoices: [Int?] {
        Panel.refreshPresets.contains(panel.refreshSeconds) ? Panel.refreshPresets
            : Panel.refreshPresets + [panel.refreshSeconds]
    }

    // MARK: Options

    public var statUnit: String {
        get {
            if case let .stat(options) = panel.options {
                options.unit ?? ""
            } else {
                ""
            }
        }
        set {
            guard case var .stat(options) = panel.options else { return }
            options.unit = newValue.isEmpty ? nil : newValue
            panel.options = .stat(options)
        }
    }

    /// Fraction digits 0…4; `nil` is Auto. Out-of-range values clamp.
    public var statDecimals: Int? {
        get {
            if case let .stat(options) = panel.options {
                options.decimals
            } else {
                nil
            }
        }
        set {
            guard case var .stat(options) = panel.options else { return }
            options.decimals = newValue.map { min(max($0, 0), 4) }
            panel.options = .stat(options)
        }
    }

    public var barX: String? {
        get {
            if case let .bar(options) = panel.options {
                options.x
            } else {
                nil
            }
        }
        set {
            guard case var .bar(options) = panel.options else { return }
            options.x = newValue
            panel.options = .bar(options)
        }
    }

    public var barY: String? {
        get {
            if case let .bar(options) = panel.options {
                options.y
            } else {
                nil
            }
        }
        set {
            guard case var .bar(options) = panel.options else { return }
            options.y = newValue
            panel.options = .bar(options)
        }
    }

    public var lineX: String? {
        get {
            if case let .line(options) = panel.options {
                options.x
            } else {
                nil
            }
        }
        set {
            guard case var .line(options) = panel.options else { return }
            options.x = newValue
            panel.options = .line(options)
        }
    }

    /// The Series by popup (D-120) of a line or bar: the column whose values name the series; `nil` is None (a
    /// line then keeps the inferred split).
    public var seriesBy: String? {
        get {
            switch panel.options {
            case let .line(options): options.seriesBy
            case let .bar(options): options.seriesBy
            case .stat, .table: nil
            }
        }
        set {
            switch panel.options {
            case var .line(options):
                options.seriesBy = newValue
                panel.options = .line(options)
            case var .bar(options):
                options.seriesBy = newValue
                panel.options = .bar(options)
            case .stat, .table:
                break
            }
        }
    }

    public var lineSeries: [String] {
        if case let .line(options) = panel.options {
            options.series
        } else {
            []
        }
    }

    /// Adds `name` to the series, or removes it, keeping result-column order.
    public func toggleSeries(_ name: String) {
        guard case var .line(options) = panel.options else { return }
        if options.series.contains(name) {
            options.series.removeAll { $0 == name }
        } else {
            options.series.append(name)
            let order = numericColumns
            options.series.sort { (order.firstIndex(of: $0) ?? .max) < (order.firstIndex(of: $1) ?? .max) }
        }
        panel.options = .line(options)
    }

    // MARK: Columns of the last preview

    /// Every column of the last successful preview.
    public var resultColumns: [QueryResult.Column] {
        previewState.result?.columns ?? []
    }

    /// Names a category or x axis can use: text and date-time columns.
    public var categoryColumns: [String] {
        resultColumns.filter { $0.type == .text || $0.type == .datetime }.map(\.name)
    }

    /// Names the Series by popup offers: text columns (D-120).
    public var textColumns: [String] {
        resultColumns.filter { $0.type == .text }.map(\.name)
    }

    /// Names a value axis or series can use: number columns.
    public var numericColumns: [String] {
        resultColumns.filter { $0.type == .number }.map(\.name)
    }

    /// Fills options the user has not set (or whose column is not in the result) from the result's column
    /// types: the first text or date-time column becomes x, the first number column y, all number columns the
    /// line series; a Series by column the result lacks goes back to None. Choices that still name a result column
    /// are kept. Stat and table have nothing to infer.
    public func applyInferredOptions() {
        guard previewState.result != nil else { return }
        let names = Set(resultColumns.map(\.name))
        let x = categoryColumns.first
        switch panel.options {
        case var .bar(options):
            if options.x.map(names.contains) != true {
                options.x = x
            }
            if options.y.map(names.contains) != true {
                options.y = numericColumns.first(where: { $0 != options.x })
            }
            if options.seriesBy.map(names.contains) == false {
                options.seriesBy = nil
            }
            panel.options = .bar(options)
        case var .line(options):
            if options.x.map(names.contains) != true {
                options.x = x
            }
            options.series = options.series.filter(names.contains)
            if options.series.isEmpty {
                options.series = numericColumns.filter { $0 != options.x }
            }
            if options.seriesBy.map(names.contains) == false {
                options.seriesBy = nil
            }
            panel.options = .line(options)
        case .stat, .table:
            break
        }
    }

    // MARK: Preview

    /// Whether the SQL has anything to run.
    public var canPreview: Bool {
        !panel.sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Runs the draft's SQL through `preview`. A newer run supersedes an older one still in flight.
    public func runPreview() async {
        guard canPreview else {
            previewState = .idle
            return
        }
        generation += 1
        previewRuns += 1
        let mine = generation
        previewState = .running
        let state: PanelPreviewState
        var note: String?
        do {
            let run = try await preview(panel)
            note = run.bucketNote
            state = .result(run.result)
        } catch {
            state = Self.state(for: error)
        }
        guard mine == generation else { return }
        if previewBucketNote != note {
            previewBucketNote = note
        }
        previewState = state
        applyInferredOptions()
    }

    /// A failed run as the card reports it (``PanelRunner/state(for:)``), so the preview and the card show the same
    /// error text, location and timeout.
    static func state(for error: any Error) -> PanelPreviewState {
        switch PanelRunner.state(for: error) {
        case let .timedOut(duration): .timedOut(duration)
        case let .failed(message, offset): .failed(message: message, offset: offset)
        case .idle, .loading, .loaded: .failed(message: String(describing: error), offset: nil)
        }
    }

    /// What the Preview row draws now: the card's state for the draft's options, or the rows. The visualization is
    /// shaped once per result and options (`shapedPreview`): the pane's body re-runs on every keystroke in the SQL
    /// field, and re-shaping a 1,000-row line there cost about 6 ms a key (dash-perf, 2026-11-14).
    var previewContent: PanelPreviewContent {
        guard previewMode == .visualization, case let .result(result) = previewState else {
            return PanelPreviewContent(state: previewState, options: panel.options, mode: previewMode)
        }
        let options = panel.options
        let data: PanelData
        if let shaped = shapedPreview, shaped.options == options, shaped.result == result {
            data = shaped.data
        } else {
            data = PanelData.make(result, options: options)
            shapedPreview = ShapedPreview(result: result, options: options, data: data)
        }
        // As `PanelPreviewState.cardState(options:)` builds it.
        return .body(.loaded(data, updatedAt: .distantPast, isTruncated: result.isTruncated))
    }

    /// The last preview result shaped for the options it was shaped with.
    private struct ShapedPreview {
        var result: QueryResult
        var options: PanelOptions
        var data: PanelData
    }

    // MARK: Time range helper (D-119)

    /// The Column menu: the last preview's columns, timestamp-looking ones first.
    public var timeRangeColumnChoices: [String] {
        TimeRangeInsert.columnChoices(resultColumns)
    }

    /// What a blank Column field stands for.
    public var defaultTimeRangeColumn: String {
        TimeRangeInsert.defaultColumn(resultColumns)
    }

    public var effectiveTimeRangeColumn: String {
        let typed = timeRangeColumn.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? defaultTimeRangeColumn : typed
    }

    /// "Use dashboard time range" is off once the SQL names `:from`.
    public var canInsertTimeRange: Bool {
        TimeRangeInsert.canInsert(into: panel.sql)
    }

    /// Places `<column> BETWEEN :from AND :to` by reading the statement (`TimeRangeInsert.place`: the WHERE, else
    /// after the FROM, else at the caret) and moves the caret after it; the SQL field follows ``sqlCaret``.
    public func insertTimeRange() {
        guard canInsertTimeRange else { return }
        let edit = TimeRangeInsert.place(column: effectiveTimeRangeColumn, into: panel.sql, caret: sqlCaret)
        panel.sql = edit.sql
        sqlCaret = edit.caret
        timeRangePlacement = edit.placement
    }

    /// The preview ran a statement that names neither `:from` nor `:to` (the "No time range" marker).
    public var previewShowsNoTimeRange: Bool {
        TimeRangeMarker.shows(for: previewState.result)
    }

    // MARK: Save gate

    /// The draft's own errors, minus overlap, which only the whole dashboard can judge.
    public var blockingIssues: [DashboardIssue] {
        panel.issues(columns: columns).filter { $0.code != .overlap }
    }

    /// Save is enabled when the draft has no blocking issue.
    public var canSave: Bool {
        blockingIssues.isEmpty
    }

    /// The first blocking issue's message, for the footer.
    public var saveBlocker: String? {
        blockingIssues.first?.message
    }
}
