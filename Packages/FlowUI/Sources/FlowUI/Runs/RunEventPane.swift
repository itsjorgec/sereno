// RunEventPane — the Event pane (DESIGN §9 "Event pane", D-27): the selected step's name and slug with "Test this
// action", Input / Output / Error underline tabs, and the JSON viewer (tree/raw, search, collapse, click-to-copy,
// `{{ slug.path }}` key copies, Copy JSON, the 256 KB truncation marker).

import FlowEngine
import SwiftUI

struct RunEventPane: View {
    @Bindable var runs: RunsModel

    var body: some View {
        VStack(spacing: 0) {
            RunsPaneHead(title: "Event")
            if let step = runs.selectedStep {
                detailHead(step)
                UnderlineTabs(selection: $runs.eventTab, tabs: RunEventTab.allCases, accessibilityLabel: "Event data") {
                    $0 == .error && step.execution.error != nil ? "Error •" : $0.title
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DesignTokens.Spacing.sp3)
                content(step)
            } else {
                RunsEmptyText(
                    runs.selectedRow == nil
                        ? "Select a run to inspect its steps."
                        : "Select a node on the canvas or a step in the list to inspect its input, output, and error."
                )
                Spacer(minLength: 0)
            }
        }
    }

    private func detailHead(_ step: RunStep) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                .fill(DesignTokens.Colors.category(step.execution.actionType.category))
                .frame(width: RunsMetrics.typeTileSize, height: RunsMetrics.typeTileSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(step.title)
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Text("\(step.slug.rawValue) · \(step.execution.actionType.label)")
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
            Spacer(minLength: DesignTokens.Spacing.sp2)
            if step.execution.status == .waiting, runs.canCancel(step.execution.runID) {
                // D-145: the waiting step's header holds a secondary "Cancel run…".
                SecondaryButton(ApprovalRunText.cancelMenuTitle, density: .dense) {
                    runs.requestCancel(step.execution.runID)
                }
            }
            if canTest(step) {
                SecondaryButton("Test this action", systemImage: "play", density: .dense) {
                    runs.testSelectedStep()
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp2)
    }

    /// Triggers are not executors (ADR 0023 §5) and a deleted action cannot be tested.
    private func canTest(_ step: RunStep) -> Bool {
        guard let row = runs.selectedRow, let action = runs.flow(of: row.run)?.action(step.slug) else { return false }
        return !action.isTrigger
    }

    @ViewBuilder
    private func content(_ step: RunStep) -> some View {
        let tab = runs.eventTab
        if tab == .output, let line = runs.approvalOutputLine(for: step) {
            approvalSummary(line, comment: ApprovalRunText.commentLine(step.execution))
        }
        let command = step.execution.actionType == .runCommand ? runCommandText(step) : nil
        if tab == .output, let command, command.summary != nil || command.errorOutput != nil {
            runCommandHead(command)
        }
        if tab == .input, let command, let params = command.params {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                JSONViewer(value: params, rootSlug: step.slug.rawValue + ".params", onToast: { runs.app.message = $0 })
                    .id("\(step.id)-params")
                if let ran = command.ran {
                    RunCommandLine(text: ran)
                }
            }
            .padding(DesignTokens.Spacing.sp2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if let value = RunSteps.value(of: step.execution, tab: tab) {
            JSONViewer(
                value: value,
                rootSlug: tab == .input ? step.inputSlug : step.slug.rawValue,
                onToast: { runs.app.message = $0 }
            )
            .id("\(step.id)-\(tab.rawValue)")
            .padding(DesignTokens.Spacing.sp2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if tab == .output, step.execution.status == .waiting, runs.approvalOutputLine(for: step) != nil {
            // The asked line says it all (D-145).
            Spacer(minLength: 0)
        } else {
            RunsEmptyText(RunSteps.emptyText(of: step.execution, tab: tab))
            Spacer(minLength: 0)
        }
    }

    /// The Approval's line above the JSON (D-145): what it asked while waiting, else the decision; the comment in
    /// quotes under it when there is one.
    /// What the Event pane shows for a Run Command step (D-167).
    private struct RunCommandStepText {
        var summary: String?
        var errorOutput: RunCommandRunText.ErrorOutput?
        var params: JSONValue?
        var ran: String?
    }

    private func runCommandText(_ step: RunStep) -> RunCommandStepText {
        let execution = step.execution
        let flowAction = runs.selectedRow.flatMap { runs.flow(of: $0.run)?.action(step.slug) }
        let slug = execution.output?.objectValue?["command"]?.stringValue
            ?? flowAction.map { RunCommandForm.slug($0.config) } ?? step.slug.rawValue
        let params = RunCommandRunText.params(output: execution.output)
        return RunCommandStepText(
            summary: RunCommandRunText.summary(slug: slug, output: execution.output, error: execution.error),
            errorOutput: RunCommandRunText.errorOutput(output: execution.output, error: execution.error),
            params: params,
            ran: RunCommandRunText.ranLine(
                slug: slug, params: params, spec: runs.app.commandCatalog?.command(slug)?.spec
            )
        )
    }

    private func runCommandHead(_ text: RunCommandStepText) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if let summary = text.summary {
                RunCommandLine(text: summary)
            }
            if let errorOutput = text.errorOutput {
                RunCommandErrorOutput(title: errorOutput.title, text: errorOutput.text)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.top, DesignTokens.Spacing.sp2)
    }

    private func approvalSummary(_ line: String, comment: String?) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(line)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let comment {
                Text(comment)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.top, DesignTokens.Spacing.sp2)
        .accessibilityElement(children: .combine)
    }
}
