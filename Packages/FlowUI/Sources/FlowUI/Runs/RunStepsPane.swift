// RunStepsPane — the Steps pane (DESIGN §9 "Steps pane", D-22): the selected run's summary with "Re-run with this
// event", then its executions in graph order with status dot, name (and attempt) and duration.

import FlowEngine
import SwiftUI

struct RunStepsPane: View {
    let runs: RunsModel

    var body: some View {
        VStack(spacing: 0) {
            RunsPaneHead(title: "Steps") {
                if runs.selectedRow != nil {
                    CopyButton("Copy run JSON") { runs.copySelectedRunJSON() }
                }
            }
            if let row = runs.selectedRow {
                summary(row)
                RunsHairline()
                list
            } else {
                RunsEmptyText("Select a run")
                Spacer(minLength: 0)
            }
        }
    }

    private func summary(_ row: RunRow) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                RunStatusGlyph(status: row.run.status)
                Text(RunRowText.status(row.run.status))
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(CanvasRunStyle.durationText(row.durationMilliseconds(now: runs.now)))
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            Text(meta(row))
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(2)
            if let error = row.run.error {
                Text("\(error.code): \(error.message)")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .foregroundStyle(DesignTokens.Colors.danger)
                    .lineLimit(2)
            }
            SecondaryButton("Re-run with this event", systemImage: "arrow.clockwise", density: .dense) {
                runs.rerunSelected()
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp2)
    }

    private func meta(_ row: RunRow) -> String {
        let trigger = RunRowText.trigger(row, flow: runs.flow(of: row.run))
        let started = RunRowText.startTime(row.run.startedAt, now: runs.now, calendar: runs.calendar)
        return "\(trigger) · \(started)"
    }

    @ViewBuilder
    private var list: some View {
        let steps = runs.steps
        if steps.isEmpty {
            RunsEmptyText(runs.selectedRow?.run.status == .running ? "Starting…" : "No steps recorded.")
            Spacer(minLength: 0)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(steps) { step in
                        RunStepRow(
                            step: step, isSelected: step.id == runs.selectedStepID, timeLeft: runs.timeLeft(for: step)
                        ) {
                            runs.selectStep(step.id)
                        }
                        .contextMenu {
                            Button("Copy JSON") { runs.copyStepJSON(step) }
                        }
                    }
                }
            }
            .accessibilityLabel("Run steps")
        }
    }
}

struct RunStepRow: View {
    let step: RunStep
    let isSelected: Bool
    /// A waiting Approval step's "8 min left" (D-145), in the duration column.
    var timeLeft: String?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                RunStepDot(status: step.execution.status)
                Text(step.title)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: DesignTokens.Spacing.sp1)
                Text(duration)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .padding(.vertical, DesignTokens.Spacing.sp1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(step.title), \(step.execution.status.rawValue), \(duration)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var duration: String {
        timeLeft ?? step.execution.durationMilliseconds.map(CanvasRunStyle.durationText) ?? "—"
    }

    private var background: Color {
        if isSelected {
            return DesignTokens.Colors.accentSoft(for: colorScheme)
        }
        return hovering ? DesignTokens.Colors.surfaceHover : .clear
    }
}

/// The step status dot (mockup 03 `.step-status`): ok `success`, error `danger`, running pulsing `accent`,
/// cancelled `warning`, waiting a hollow `accent` ring (D-145).
struct RunStepDot: View {
    let status: ExecutionStatus

    var body: some View {
        switch status {
        case .succeeded: StatusDot(.ok)
        case .failed: StatusDot(.error)
        case .running: StatusDot(.running)
        case .waiting:
            Circle()
                .strokeBorder(DesignTokens.Colors.accent, lineWidth: RunsMetrics.waitingRing)
                .frame(width: DesignTokens.Spacing.sp2, height: DesignTokens.Spacing.sp2)
                .accessibilityLabel("Waiting")
        case .cancelled:
            Circle()
                .fill(DesignTokens.Colors.warning)
                .frame(width: DesignTokens.Spacing.sp2, height: DesignTokens.Spacing.sp2)
                .accessibilityLabel("Cancelled")
        }
    }
}
