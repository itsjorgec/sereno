// CommandSheets — the two sheets of Settings › Commands: approving a script (D-165: the warning, for "Review
// changes…" the unified diff against the approved copy, the whole file read-only, the short SHA-256, Cancel and
// "Approve…", whose click asks owner authentication every time) and the Test run parameters (D-164: one literal
// control per declared parameter, Run / Cancel).

import FlowEngine
import SwiftUI

struct CommandApprovalSheet: View {
    let review: CommandApprovalReview
    let working: Bool
    let onCancel: () -> Void
    let onApprove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text(review.title)
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(review.message)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let diff = review.diff {
                CommandDiffView(lines: diff)
            }
            ScrollView([.vertical, .horizontal]) {
                Text(review.text)
                    .font(DesignTokens.Typography.template)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .textSelection(.enabled)
                    .padding(DesignTokens.Spacing.sp2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: fileHeight)
            .background(
                DesignTokens.Colors.surfaceSunken,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .accessibilityLabel("Script file")
            Text(CommandsText.sheetHash(review.sha256))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .textSelection(.enabled)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer(minLength: 0)
                SecondaryButton("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Approve…", action: onApprove)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(working)
            }
            .padding(.top, DesignTokens.Spacing.sp1)
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.commandSheetWidth)
        .background(DesignTokens.Colors.surface)
        .escapeAction { onCancel() }
    }

    /// The file view grows with the file up to 320 pt (a scroll view in a sheet needs an explicit height).
    private var fileHeight: CGFloat {
        let lines = CGFloat(review.text.split(separator: "\n", omittingEmptySubsequences: false).count)
        let lineHeight = DesignTokens.Spacing.sp4
        return min(DesignTokens.Metrics.commandFileMaxHeight, lines * lineHeight + DesignTokens.Spacing.sp4)
    }
}

/// The unified diff, removed lines on a `danger` tint and added lines on a `success` tint (D-165).
struct CommandDiffView: View {
    let lines: [CommandDiffLine]

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                if lines.isEmpty {
                    Text("The content is the same as the approved copy.")
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.marker + line.text)
                        .font(DesignTokens.Typography.template)
                        .foregroundStyle(line.kind == .gap
                            ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                        .padding(.horizontal, DesignTokens.Spacing.sp2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(tint(line.kind))
                }
            }
            .padding(.vertical, DesignTokens.Spacing.sp1)
        }
        .frame(height: height)
        .background(DesignTokens.Colors.surfaceSunken, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .accessibilityLabel("Changes since the approved copy")
    }

    private var height: CGFloat {
        let rows = CGFloat(max(lines.count, 1))
        return min(
            DesignTokens.Metrics.commandDiffMaxHeight,
            rows * DesignTokens.Spacing.sp4 + DesignTokens.Spacing.sp2
        )
    }

    private func tint(_ kind: CommandDiffLine.Kind) -> Color {
        switch kind {
        case .added: DesignTokens.Colors.successSoft
        case .removed: DesignTokens.Colors.dangerSoft
        case .same, .gap: Color.clear
        }
    }
}

/// The Test run parameters (D-164): literals only, with the D-166 control per type and its error under it.
struct CommandTestRunSheet: View {
    @Binding var request: CommandTestRequest?
    let onCancel: () -> Void
    let onRun: () -> Void

    var body: some View {
        SheetFrame(title: "Test run “\(request?.name ?? "")”") {
            if let current = request {
                ForEach(current.drafts.indices, id: \.self) { index in
                    field(index, draft: current.drafts[index])
                }
                Text("Runs the script now with these values.")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        } buttons: {
            SecondaryButton("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Run", action: run)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!(request?.canRun ?? false))
        }
        .escapeAction { onCancel() }
        .submitAction { run() }
    }

    private func run() {
        guard request?.canRun == true else { return }
        onRun()
    }

    @ViewBuilder
    private func field(_ index: Int, draft: CommandParamDraft) -> some View {
        let message = draft.problem.map { FieldMessage.error($0) }
        switch draft.param.type {
        case .boolean:
            LabeledRow(draft.label) {
                AccentSwitch(draft.label, isOn: binding(index, draft, \.flag))
            }
        case let .enumeration(members):
            LabeledRow(draft.label, message: message) {
                SelectControl(
                    draft.label,
                    options: (draft.param.isRequired ? [] : [FieldKind.Option(value: "", title: "None")])
                        + members.map { FieldKind.Option($0) },
                    selection: binding(index, draft, \.text)
                )
            }
        case .string, .integer, .number:
            LabeledRow(draft.label, message: message) {
                TextFieldControl(
                    draft.label,
                    text: binding(index, draft, \.text),
                    monospaced: draft.param.type != .string
                )
            }
        }
    }

    /// A binding into draft `index`; `fallback` answers while the sheet closes and the request is gone.
    private func binding<Value>(
        _ index: Int, _ fallback: CommandParamDraft, _ path: WritableKeyPath<CommandParamDraft, Value>
    ) -> Binding<Value> {
        Binding(
            get: {
                guard let drafts = request?.drafts,
                      drafts.indices.contains(index) else { return fallback[keyPath: path] }
                return drafts[index][keyPath: path]
            },
            set: { value in
                guard let count = request?.drafts.count, index < count else { return }
                request?.drafts[index][keyPath: path] = value
            }
        )
    }
}

#Preview("Approve a script") {
    CommandApprovalSheet(review: CommandsPreview.review(change: false), working: false, onCancel: {}, onApprove: {})
}

#Preview("Review changes") {
    CommandApprovalSheet(review: CommandsPreview.review(change: true), working: false, onCancel: {}, onApprove: {})
}

#Preview("Test run parameters") {
    @Previewable @State var request: CommandTestRequest? = CommandsPreview.testRequest()
    CommandTestRunSheet(request: $request, onCancel: {}, onRun: {})
}
