// InspectorSlot — the inspector's place in the shell (DESIGN §8 header, §5 multi-select). Shows the selection
// summary: the Flow with nothing selected, a single action's header, or "N actions selected" with bulk
// Enable / Disable / Delete. The full inspector (#14) is task 6.7.

import FlowEngine
import SwiftUI

struct InspectorSlot: View {
    @Bindable var document: EditorDocument

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
                content
                issuesSection
            }
            .padding(DesignTokens.Spacing.sp4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DesignTokens.Colors.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }

    @ViewBuilder
    private var content: some View {
        let selected = document.flow.actions.filter { document.selection.contains($0.slug) }
        switch selected.count {
        case 0:
            flowSummary
        case 1:
            actionHeader(selected[0])
        default:
            multiSelection(selected)
        }
    }

    private var flowSummary: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(document.flow.name)
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(document.flow.slug.rawValue)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text("\(document.flow.actions.count) actions · \(document.flow.edges.count) connections · version "
                + "\(document.flow.version)")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }

    private func actionHeader(_ action: Action) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                    .fill(DesignTokens.Colors.category(action.category))
                    .frame(width: DesignTokens.Metrics.nodeStripeWidth, height: DesignTokens.Spacing.sp5)
                Text(action.name)
                    .font(DesignTokens.Typography.panelTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            Text(action.slug.rawValue)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text("\(action.type.label) — \(action.type.summaryDescription)")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text("The action form arrives with the inspector (task 6.7).")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .padding(.top, DesignTokens.Spacing.sp2)
        }
    }

    private func multiSelection(_ selected: [Action]) -> some View {
        let slugs = Set(selected.map(\.slug))
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("\(selected.count) actions selected")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Button("Enable") { document.setEnabled(true, for: slugs) }
                    .buttonStyle(.shell(.secondary))
                    .disabled(selected.allSatisfy(\.enabled))
                Button("Disable") { document.setEnabled(false, for: slugs) }
                    .buttonStyle(.shell(.secondary))
                    .disabled(!selected.contains(where: \.enabled))
                Button("Delete") { document.deleteActions(slugs, reconnecting: true) }
                    .buttonStyle(.shell(.secondary))
            }
        }
    }

    @ViewBuilder
    private var issuesSection: some View {
        let relevant = document.selection.isEmpty
            ? document.issues
            : document.issues.filter { $0.action.map(document.selection.contains) ?? false }
        if !relevant.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                ForEach(Array(relevant.enumerated()), id: \.offset) { _, issue in
                    Label(
                        issue.message,
                        systemImage: issue.severity == .error
                            ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
                    )
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(issue.severity == .error
                        ? DesignTokens.Colors.danger : DesignTokens.Colors.textPrimary)
                }
            }
            .padding(DesignTokens.Spacing.sp3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                relevant.contains { $0.severity == .error } ? DesignTokens.Colors.dangerSoft
                    : DesignTokens.Colors.warningSoft,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
            )
        }
    }
}

#Preview("Inspector — one action") {
    InspectorSlot(document: ShellPreview.document(selecting: ["check"]))
        .frame(width: PaneLayout.inspectorDefault, height: ShellMetrics.minimumWindow.height)
}

#Preview("Inspector — multi-select") {
    InspectorSlot(document: ShellPreview.document(selecting: ["lamp", "notify"]))
        .frame(width: PaneLayout.inspectorDefault, height: ShellMetrics.minimumWindow.height)
}
