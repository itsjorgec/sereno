// PanelPreviewPane — the Preview row of the panel editor (D-66): the query result as a small grid for every
// visualization, the row count, a "Truncated" chip, the "No time range" marker (D-119), the SQL error with its
// position, and the timeout text.
// Wave 1 draws no charts here; 8.7 owns the stat, bar and line renderers and the shell shows those on the card.

import FlowEngine
import FlowStore
import SwiftUI

struct PanelPreviewPane: View {
    let state: PanelPreviewState

    /// Rows of height the grid shows before it scrolls.
    static let visibleRows = 6

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            switch state {
            case .idle:
                note("Run the query to see its result. ⌘↩ runs it.")
            case .running:
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    ProgressView().controlSize(.small)
                    note("Running…")
                }
            case let .result(result):
                summary(result)
                PreviewGrid(result: result)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityLabel("Query error: \(message)")
            case .timedOut:
                Label(PanelEditorModel.timeoutText, systemImage: "clock.badge.exclamationmark")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.warning)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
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
            Spacer(minLength: 0)
            if TimeRangeMarker.shows(for: result) {
                TimeRangeMarkerText()
            }
        }
    }
}

/// A read-only grid of a `QueryResult`: header, then rows, scrolling both ways. Not `DataGrid`, which is bound to
/// `DataModel`'s paging, sorting and selection. `TopLeadingScrollView` keeps a small result at the top-leading
/// corner rather than centred.
private struct PreviewGrid: View {
    let result: QueryResult

    private var minHeight: CGFloat {
        DesignTokens.Metrics.rowHeight * CGFloat(DesignTokens.Metrics.dashboardPreviewMinRows)
    }

    var body: some View {
        TopLeadingScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(result.rows.indices, id: \.self) { index in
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
                        Text("No rows")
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
        .frame(minHeight: minHeight, maxHeight: .infinity)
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
        columns: [.init(name: "device", type: .text), .init(name: "count", type: .number)],
        rows: [["Porch", 12], ["Garage", 7]], isTruncated: true, duration: .milliseconds(4)
    )
    return ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            PanelPreviewPane(state: .result(result))
            PanelPreviewPane(state: .failed(message: "no such column: foo (line 1, column 8)"))
            PanelPreviewPane(state: .timedOut)
            PanelPreviewPane(state: .idle)
        }
    }
}
