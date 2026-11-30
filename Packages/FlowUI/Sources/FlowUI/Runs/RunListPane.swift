// RunListPane — the Runs pane (DESIGN §9 "Run row", filters; D-21, D-25, D-26): status chips, date and action
// type popups, then the run rows newest first with paging at the end.

import FlowEngine
import SwiftUI

struct RunListPane: View {
    @Bindable var runs: RunsModel

    var body: some View {
        VStack(spacing: 0) {
            RunsPaneHead(title: "Runs")
            filters
            RunsHairline()
            list
        }
    }

    // MARK: Filters

    private var filters: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            ChipRow {
                ForEach(RunStatus.chipOrder, id: \.self) { status in
                    let isOn = runs.filters.statuses.contains(status)
                    Button { runs.filters.toggle(status) } label: {
                        Chip(status.chipTitle, style: isOn ? .accent : .neutral)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show \(status.chipTitle.lowercased()) runs")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Filter by status")
            HStack(spacing: DesignTokens.Spacing.sp1) {
                PopupButton(
                    selection: Binding(
                        get: { runs.filters.date },
                        set: { runs.filters.date = $0 ?? .all }
                    ),
                    items: RunDateFilter.allCases.map { PopupItem($0, title: $0.title) },
                    accessibilityLabel: "Filter by date"
                )
                PopupButton(
                    selection: Binding(
                        get: { runs.filters.actionType?.rawValue ?? Self.allTypes },
                        set: { runs.filters.actionType = $0.flatMap(ActionType.init(rawValue:)) }
                    ),
                    items: [PopupItem(Self.allTypes, title: "All types")]
                        + runs.actionTypeChoices.map { PopupItem($0.rawValue, title: $0.label) },
                    accessibilityLabel: "Filter by action type"
                )
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp2)
    }

    private static let allTypes = "all"

    // MARK: List

    @ViewBuilder
    private var list: some View {
        let rows = runs.visibleRows
        if runs.scope == .none {
            RunsEmptyText("Open a Flow to see its runs.")
            Spacer(minLength: 0)
        } else if rows.isEmpty, !runs.isLoading, !runs.hasMore {
            RunsEmptyText(runs.filters.isDefault ? "No runs yet" : "No runs match these filters.")
            Spacer(minLength: 0)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            RunRowView(
                                row: row,
                                flow: runs.flow(of: row.run),
                                showsFlowName: runs.scope == .allFlows,
                                now: runs.now,
                                calendar: runs.calendar,
                                isSelected: row.id == runs.selectedRunID,
                                approvalLine: runs.approvalLine(for: row)
                            ) {
                                runs.select(row.id)
                            }
                            .id(row.id)
                            .contextMenu {
                                // D-145: "Cancel run…" leads a waiting run's menu; no other run offers it.
                                if row.run.status == .waiting {
                                    Button(ApprovalRunText.cancelMenuTitle) { runs.requestCancel(row.id) }
                                }
                            }
                        }
                        if runs.hasMore {
                            TextButton(runs.isLoading ? "Loading…" : "Load more") { runs.loadMore() }
                                .padding(DesignTokens.Spacing.sp2)
                                .onAppear { runs.loadMore() }
                        }
                    }
                }
                .onChange(of: runs.selectedRunID) { _, id in
                    if let id {
                        withAnimation(DesignTokens.Motion.animation(DesignTokens.Motion.fast, reduceMotion: true)) {
                            proxy.scrollTo(id)
                        }
                    }
                }
            }
            .accessibilityLabel("Run history")
        }
    }
}

/// One run (D-21): status glyph; start time; "<trigger> · <duration>" (with the Flow name in all-Flows mode).
struct RunRowView: View {
    let row: RunRow
    let flow: Flow?
    let showsFlowName: Bool
    let now: Date
    let calendar: Calendar
    let isSelected: Bool
    /// A waiting or cancelled Approval run's secondary line (D-145), in place of "<trigger> · <duration>".
    var approvalLine: String?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sp2) {
                RunStatusGlyph(status: row.run.status)
                VStack(alignment: .leading, spacing: RunsMetrics.hairline) {
                    Text(RunRowText.startTime(row.run.startedAt, now: now, calendar: calendar))
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                    Text(secondary)
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .padding(.vertical, DesignTokens.Spacing.sp2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .overlay(alignment: .bottom) { RunsHairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(RunRowText.status(row.run.status)), "
                + "\(RunRowText.startTime(row.run.startedAt, now: now, calendar: calendar)), \(secondary)"
        )
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var secondary: String {
        let text = approvalLine ?? RunRowText.secondary(row, flow: flow, now: now)
        guard showsFlowName else { return text }
        return (flow?.name ?? "Deleted Flow") + " · " + text
    }

    private var background: Color {
        if isSelected {
            return DesignTokens.Colors.accentSoft(for: colorScheme)
        }
        return hovering ? DesignTokens.Colors.surfaceHover : .clear
    }
}

/// D-21 glyphs: ✓ `success`, ✕ `danger`, spinner `accent`, ⚠ `warning`; a waiting run `hand.raised` in `accent`
/// (D-145).
struct RunStatusGlyph: View {
    let status: RunStatus

    var body: some View {
        Group {
            switch status {
            case .succeeded:
                Image(systemName: "checkmark").foregroundStyle(DesignTokens.Colors.success)
            case .failed:
                Image(systemName: "xmark").foregroundStyle(DesignTokens.Colors.danger)
            case .aborted:
                Image(systemName: "exclamationmark.triangle").foregroundStyle(DesignTokens.Colors.warning)
            case .running:
                ProgressView()
                    .controlSize(.mini)
                    .tint(DesignTokens.Colors.accent)
            case .waiting:
                Image(systemName: "hand.raised").foregroundStyle(DesignTokens.Colors.accent)
            }
        }
        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightBold))
        .frame(width: RunsMetrics.glyphSize, height: RunsMetrics.glyphSize)
        .accessibilityLabel(RunRowText.status(status))
    }
}

extension RunStatus {
    /// The chips' order (mockup 03).
    static let chipOrder: [RunStatus] = [.succeeded, .failed, .running, .waiting, .aborted]

    var chipTitle: String {
        switch self {
        case .succeeded: "Success"
        case .failed: "Error"
        case .running: "Running"
        case .aborted: "Aborted"
        case .waiting: "Waiting"
        }
    }
}
