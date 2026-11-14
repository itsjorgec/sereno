// PanelCardView — one dashboard panel (D-65): `surfaceRaised` card with a `border` hairline, a header with the
// title, the grid's drag grip in edit mode and the panel menu; the visualization or its state in the body; the
// "Updated … ago · N rows" footer with a `warning` chip when the result was truncated and the `textTertiary` "No
// time range" marker when the query names neither `:from` nor `:to` (D-119). The grid (task 8.6) mounts
// one per cell and owns layout, selection and the actions behind the menu.

import FlowEngine
import FlowStore
import SwiftUI

public struct PanelCardView: View {
    private let panel: Panel
    private let runner: PanelRunner
    private let isEditingLayout: Bool
    private let isSelected: Bool
    private let onEdit: () -> Void
    private let onDuplicate: () -> Void
    private let onDelete: () -> Void
    private let dragGrip: AnyView?

    /// `dragGrip` is shown in the header only while `isEditingLayout`; `nil` hides it.
    public init(
        panel: Panel,
        runner: PanelRunner,
        isEditingLayout: Bool,
        isSelected: Bool,
        onEdit: @escaping () -> Void,
        onDuplicate: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        dragGrip: AnyView? = nil
    ) {
        self.panel = panel
        self.runner = runner
        self.isEditingLayout = isEditingLayout
        self.isSelected = isSelected
        self.onEdit = onEdit
        self.onDuplicate = onDuplicate
        self.onDelete = onDelete
        self.dragGrip = dragGrip
    }

    public var body: some View {
        #if DEBUG
            let _ = DashboardProbe.hit(.cards) // swiftlint:disable:this redundant_discardable_let
        #endif
        let state = runner.state(for: panel.id)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            header
            PanelBody(state: state, sql: panel.sql)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if case let .loaded(data, updatedAt, isTruncated) = state {
                PanelFooter(
                    updatedAt: updatedAt, rowCount: data.rowCount, isTruncated: isTruncated,
                    showsNoTimeRange: TimeRangeMarker.shows(for: runner.result(for: panel.id)),
                    isTable: data.isTable,
                    bucketNote: runner.coarserBucket(for: panel.id).map(TimeBucket.label)
                )
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                    .strokeBorder(DesignTokens.Colors.accent, lineWidth: DesignTokens.Metrics.hairline * 2)
            }
        }
        .tokenAnimation(DesignTokens.Motion.base, value: isSelected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PanelText.title(panel.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var header: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            if isEditingLayout, let dragGrip {
                dragGrip
            }
            Text(PanelText.title(panel.title))
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightMedium
                ))
                .foregroundStyle(PanelText.isBlank(panel.title) ? DesignTokens.Colors.textSecondary
                    : DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if runner.isRunning(panel.id), case .loaded = runner.state(for: panel.id) {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Refreshing")
            }
            menu
        }
    }

    private var menu: some View {
        Menu {
            Button("Edit…", action: onEdit)
            Button("Duplicate", action: onDuplicate)
            Divider()
            Button("Delete…", role: .destructive, action: onDelete)
        } label: {
            Image(systemName: "ellipsis")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Spacing.sp6, height: DesignTokens.Spacing.sp6)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Panel actions")
        .accessibilityLabel("Actions for \(PanelText.title(panel.title))")
    }
}

/// The visualization, or the inline state: loading, "No rows", a problem, the SQL error, the timeout.
struct PanelBody: View {
    let state: PanelState
    let sql: String

    var body: some View {
        #if DEBUG
            let _ = DashboardProbe.hit(.panelBodies) // swiftlint:disable:this redundant_discardable_let
        #endif
        switch state {
        case .idle:
            message(PanelText.notRun)
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Loading")
        case let .loaded(data, _, _):
            visualization(data.content)
        case let .failed(text, offset):
            failure(text, location: offset.flatMap { PanelText.errorLocation(sql: sql, offset: $0) })
        case let .timedOut(duration):
            Label(PanelText.timedOut(duration), systemImage: "clock.badge.exclamationmark")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.warning)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Each visualization is `Equatable` on its data: a refresh that brings back the same rows (most device-log
    /// refreshes, which run every second or two while the Home writes the log) redraws the card's footer, not the
    /// chart or the table.
    @ViewBuilder
    private func visualization(_ content: PanelData.Content) -> some View {
        switch content {
        case let .stat(stat): StatPanel(stat: stat)
        case let .table(table): TablePanel(table: table).equatable()
        case let .bar(bar): BarChartPanel(bar: bar).equatable()
        case let .line(line): LineChartPanel(line: line).equatable()
        case let .problem(problem): message(problem.description)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failure(_ text: String, location: String?) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.danger)
                .textSelection(.enabled)
            if let location {
                Text(location)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// `Updated 12 s ago · 240 rows` (`fs.sm`, `textSecondary`; a cut table: `first 200 of 1,000 rows`), ticking every
/// second for the first minute and then
/// every minute; a `warning` "Truncated at 1,000 rows" chip when the cap cut the result.
struct PanelFooter: View {
    let updatedAt: Date
    let rowCount: Int
    let isTruncated: Bool
    var showsNoTimeRange = false
    /// A table draws at most `dashboardTableRows`; the row count then reads "first 200 of N rows" (D-120).
    var isTable = false
    /// "30-min buckets" when the result was grouped coarser than the span's own (D-119 note 2026-11-14).
    var bucketNote: String?

    var body: some View {
        #if DEBUG
            let _ = DashboardProbe.hit(.footers) // swiftlint:disable:this redundant_discardable_let
        #endif
        HStack(spacing: DesignTokens.Spacing.sp2) {
            TimelineView(PanelAgeSchedule(updatedAt: updatedAt)) { context in
                #if DEBUG
                    let _ = DashboardProbe.hit(.footerTicks) // swiftlint:disable:this redundant_discardable_let
                #endif
                Text(PanelText.footer(updatedAt: updatedAt, now: context.date, rowCount: rowCount, isTable: isTable))
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let bucketNote {
                BucketNoteText(text: bucketNote)
            }
            if showsNoTimeRange {
                TimeRangeMarkerText()
            }
            if isTruncated {
                Chip(PanelText.truncated(rowCount), systemImage: "exclamationmark.triangle", style: .warning)
            }
        }
    }
}

/// "No time range" (`fs.sm`, `textTertiary`, D-119): the panel's SQL names neither `:from` nor `:to`, so the picker
/// does not change it.
struct TimeRangeMarkerText: View {
    var body: some View {
        Text(TimeRangeMarker.text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .lineLimit(1)
            .help("This panel's SQL does not use :from or :to, so the time range does not change it.")
    }
}

/// The footer's ticks (``PanelText/nextTick(after:updatedAt:)``).
/// The coarser bucket a chart was drawn with, beside the time-range marker (D-119 note 2026-11-14).
struct BucketNoteText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .lineLimit(1)
            .help("More rows than a panel can show came back, so the chart uses larger time buckets.")
    }
}

struct PanelAgeSchedule: TimelineSchedule {
    let updatedAt: Date

    func entries(from startDate: Date, mode _: TimelineScheduleMode) -> AnySequence<Date> {
        let updatedAt = updatedAt
        return AnySequence(sequence(first: startDate) { PanelText.nextTick(after: $0, updatedAt: updatedAt) })
    }
}
