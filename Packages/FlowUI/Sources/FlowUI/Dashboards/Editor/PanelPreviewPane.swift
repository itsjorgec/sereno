// PanelPreviewPane — the Preview row of the panel editor (D-66, note 2026-11-14): the chosen visualization over the
// last result, drawn by the card's own `PanelBody` from the card's own state (`PanelPreviewState.cardState`, shaped
// by `PanelData.make` with the draft's options), so the preview and the card cannot differ. Over it, after a run:
// the "N rows · M ms" line, a "Truncated" chip, the Chart · Rows control and the "No time range" marker (D-119).
// "Rows" shows the raw result as a small grid, every column, as before, drawing the first 200 rows and saying
// "Showing 200 of N rows" when it cuts (D-120). Changing the visualization or an option
// redraws from the last result without running the query again.

import FlowEngine
import FlowStore
import SwiftUI

/// What the Preview row draws under its summary line. Pure, so tests read the routing without a view.
enum PanelPreviewContent: Equatable {
    /// The card body for this state: idle, loading, the visualization or its problem, the SQL error, the timeout.
    case body(PanelState)
    /// The last result as a plain grid (Chart · Rows set to Rows).
    case rows(QueryResult)

    init(state: PanelPreviewState, options: PanelOptions, mode: PanelPreviewMode) {
        if mode == .rows, let result = state.result {
            self = .rows(result)
        } else {
            self = .body(state.cardState(options: options))
        }
    }
}

struct PanelPreviewPane: View {
    @Bindable var model: PanelEditorModel

    var body: some View {
        #if DEBUG
            let _ = DashboardProbe.hit(.previews) // swiftlint:disable:this redundant_discardable_let
        #endif
        let content = model.previewContent
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if let result = model.previewState.result {
                summary(result)
            }
            switch content {
            case let .rows(result):
                PreviewGrid(result: result)
            case let .body(state):
                PanelBody(state: state, sql: model.sql)
                    .padding(DesignTokens.Spacing.sp3)
                    .frame(maxWidth: .infinity, minHeight: PreviewGrid.minHeight, maxHeight: .infinity)
                    .background(
                        DesignTokens.Colors.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                            .strokeBorder(DesignTokens.Colors.border)
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview")
        .background {
            #if DEBUG
                PanelPreviewProbe.Recorder(content: content)
            #endif
        }
    }

    private func summary(_ result: QueryResult) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(DataFormat.queryStatus(result))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .monospacedDigit()
            if result.isTruncated {
                Chip("Truncated", style: .warning)
            }
            if model.previewMode == .rows, let showing = PanelText.showing(result.rows.count) {
                Text(showing)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .monospacedDigit()
            }
            PreviewModePicker(selection: $model.previewMode)
            Spacer(minLength: 0)
            if let note = model.previewBucketNote {
                BucketNoteText(text: note)
            }
            if TimeRangeMarker.shows(for: result) {
                TimeRangeMarkerText()
            }
        }
    }
}

/// Chart · Rows at a width where both labels show in full: `SegmentedControl`'s equal segments under `.fixedSize()`
/// each get the average label width, so a hidden sizer row, one slot per option as wide as the widest label in the
/// selected weight, sets the width (the `VisualizationPicker` pattern, FlowUI CLAUDE.md gotchas).
private struct PreviewModePicker: View {
    @Binding var selection: PanelPreviewMode

    var body: some View {
        sizer
            .hidden()
            .overlay {
                SegmentedControl(
                    selection: $selection, options: PanelPreviewMode.allCases, accessibilityLabel: "Preview shows",
                    density: .dense, title: \.title
                )
            }
            .fixedSize()
    }

    private var sizer: some View {
        HStack(spacing: DesignTokens.Metrics.hairline) {
            ForEach(PanelPreviewMode.allCases, id: \.self) { _ in
                ZStack {
                    ForEach(PanelPreviewMode.allCases, id: \.self) { option in
                        Text(option.title)
                            .font(DesignTokens.Typography.ui(
                                DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightMedium
                            ))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.sp3)
                .frame(minHeight: ControlDensity.dense.height)
            }
        }
        .accessibilityHidden(true)
    }
}

#if DEBUG
    /// What the preview last drew, for the hosted tests: `stat`, `table`, `bar`, `line`, `problem`, `rows`, `idle`,
    /// `loading`, `failed` or `timedOut`.
    @MainActor
    enum PanelPreviewProbe {
        static var drawn: [String] = []

        static func reset() {
            drawn = []
        }

        static func kind(of content: PanelPreviewContent) -> String {
            switch content {
            case .rows: "rows"
            case .body(.idle): "idle"
            case .body(.loading): "loading"
            case .body(.failed): "failed"
            case .body(.timedOut): "timedOut"
            case let .body(.loaded(data, _, _)): kind(of: data.content)
            }
        }

        static func kind(of content: PanelData.Content) -> String {
            switch content {
            case .stat: "stat"
            case .table: "table"
            case .bar: "bar"
            case .line: "line"
            case .problem: "problem"
            }
        }

        /// A zero-size view that records the pane's content when it appears and whenever it changes.
        struct Recorder: View {
            let content: PanelPreviewContent

            var body: some View {
                Color.clear
                    .frame(width: 0, height: 0)
                    .onAppear { record() }
                    .onChange(of: content) { record() }
            }

            private func record() {
                PanelPreviewProbe.drawn.append(PanelPreviewProbe.kind(of: content))
            }
        }
    }
#endif

/// A read-only grid of a `QueryResult`: header, then the first `dashboardTableRows` rows (D-120), scrolling both ways.
/// Not `DataGrid`, which is bound to
/// `DataModel`'s paging, sorting and selection. `TopLeadingScrollView` keeps a small result at the top-leading
/// corner rather than centred.
private struct PreviewGrid: View {
    let result: QueryResult

    /// The D-66 minimum: `dashboardPreviewMinRows` rows; the chart area uses the same.
    static var minHeight: CGFloat {
        DesignTokens.Metrics.rowHeight * CGFloat(DesignTokens.Metrics.dashboardPreviewMinRows)
    }

    var body: some View {
        TopLeadingScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(PanelText.drawnRows(result.rows.indices), id: \.self) { index in
                        HStack(spacing: 0) {
                            ForEach(result.columns.indices, id: \.self) { column in
                                let values = result.rows[index]
                                cell(
                                    values.indices.contains(column) ? DataFormat.cellText(values[column]) : "",
                                    column: result.columns[column], isHeader: false
                                )
                            }
                        }
                        .overlay(alignment: .bottom) {
                            DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
                        }
                    }
                    if result.rows.isEmpty {
                        Text(PanelText.noRows)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(DesignTokens.Spacing.sp2)
                    }
                } header: {
                    HStack(spacing: 0) {
                        ForEach(result.columns, id: \.name) { column in
                            cell(column.name, column: column, isHeader: true)
                        }
                    }
                    .background(DesignTokens.Colors.surfaceSunken)
                }
            }
        }
        .frame(minHeight: Self.minHeight, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control).strokeBorder(DesignTokens.Colors.border))
        .accessibilityLabel("Preview rows")
    }

    private func cell(_ text: String, column: QueryResult.Column, isHeader: Bool) -> some View {
        Text(text)
            .font(isHeader
                ? DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsSM,
                    weight: DesignTokens.Typography.weightSemibold
                )
                : DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
            .foregroundStyle(isHeader ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(width: DataMetrics.defaultWidth(for: column.type, name: column.name), alignment: .leading)
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
    }
}

#Preview("Preview pane") {
    let result = QueryResult(
        columns: [.init(name: "hour", type: .datetime), .init(name: "humidity", type: .number)],
        rows: [["2026-11-14 08:00:00", 41], ["2026-11-14 09:00:00", 44], ["2026-11-14 10:00:00", 43]],
        isTruncated: true, duration: .milliseconds(4)
    )
    let line = PanelEditorModel(
        panel: Panel(
            title: "Humidity",
            frame: GridFrame(x: 0, y: 0, width: 6, height: 4),
            visualization: .line,
            sql: "SELECT hour, humidity FROM t"
        ),
        columns: 12, preview: { _ in result }
    )
    let failing = PanelEditorModel(
        panel: Panel(
            title: "Bad",
            frame: GridFrame(x: 0, y: 0, width: 6, height: 4),
            visualization: .bar,
            sql: "SELECT foo FROM t"
        ),
        columns: 12, preview: { _ in throw QueryError(kind: .sqlite, message: "no such column: foo", offset: 7) }
    )
    return ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            PanelPreviewPane(model: line)
            PanelPreviewPane(model: failing)
        }
        .frame(height: 520)
        .task {
            await line.runPreview()
            await failing.runPreview()
        }
    }
}
