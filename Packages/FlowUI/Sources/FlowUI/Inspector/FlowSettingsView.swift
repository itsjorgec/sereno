// FlowSettingsView — the inspector with nothing selected: the Flow's name, description, tags, enabled switch and
// return action (DESIGN §8 "nothing (Flow settings)", PRD §6, D-06), plus Flow-level findings.

import FlowEngine
import SwiftUI

struct FlowSettingsView: View {
    let document: EditorDocument
    let model: AppModel?

    private var flow: Flow {
        document.flow
    }

    static let lastCompleted = "__last_completed__"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                    Text("Flow")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Text(flow.name.isEmpty ? "Untitled Flow" : flow.name)
                        .font(DesignTokens.Typography.panelTitle)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text("\(flow.slug.rawValue) · \(flow.actions.count) actions · version \(flow.version)")
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    if let note = document.slugNote {
                        Text(note)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                FlowIssuesBanner(issues: document.issues.filter { $0.action == nil })
                SectionHeader("Settings")
                LabeledRow("Name") {
                    TextFieldControl(
                        "Flow name",
                        text: Binding(get: { flow.name }, set: { document.setFlowName($0) }),
                        placeholder: "Untitled Flow"
                    )
                }
                LabeledRow("Description") {
                    TextFieldControl(
                        "Description",
                        text: Binding(get: { flow.description }, set: { document.setFlowDescription($0) }),
                        placeholder: "What this Flow does"
                    )
                }
                LabeledRow("Tags") {
                    ChipsControl("Tags", items: Binding(get: { flow.tags }, set: { document.setTags($0) }))
                }
                LabeledRow("Enabled") {
                    SwitchControl(
                        "Flow enabled",
                        isOn: Binding(
                            get: { flow.enabled },
                            set: { enabled in
                                let id = flow.id
                                Task { await model?.setEnabled(enabled, for: id) }
                            }
                        )
                    )
                    .disabled(model == nil)
                }
                LabeledRow("Return") {
                    PopupButton(
                        selection: Binding<String?>(
                            get: { flow.returnAction?.rawValue ?? Self.lastCompleted },
                            set: { value in
                                document.setReturnAction(value.flatMap { Slug(rawValue: $0) })
                            }
                        ),
                        items: [PopupItem(Self.lastCompleted, title: "Last completed action")]
                            + flow.actions.filter { !$0.isTrigger }
                            .map { PopupItem($0.slug.rawValue, title: "\($0.name) · \($0.slug.rawValue)") },
                        accessibilityLabel: "Return action"
                    )
                }
                Text("What Send to Flow in wait mode receives from this Flow.")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .padding(.leading, InspectorMetrics.controlInset)
            }
            .padding(DesignTokens.Spacing.sp4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Findings that name no action (no trigger, cycles, a bad return marker), as a banner.
struct FlowIssuesBanner: View {
    let issues: [FlowIssue]

    var body: some View {
        if !issues.isEmpty {
            let hasError = issues.contains { $0.severity == .error }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                    BannerLine(
                        text: issue.message,
                        style: issue.severity == .error ? .error : .warning
                    )
                }
            }
            .padding(DesignTokens.Spacing.sp2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                hasError ? DesignTokens.Colors.dangerSoft : DesignTokens.Colors.warningSoft,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
            )
        }
    }
}

/// One banner line with its glyph (DESIGN §8: errors `danger`, warnings `warning`, muted off-path).
struct BannerLine: View {
    let text: String
    let style: InspectorBanner.Line.Style

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: symbol)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(color)
    }

    private var symbol: String {
        switch style {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .muted: "arrow.triangle.branch"
        }
    }

    private var color: Color {
        switch style {
        case .error: DesignTokens.Colors.danger
        case .warning: DesignTokens.Colors.warning
        case .muted: DesignTokens.Colors.textSecondary
        }
    }
}
