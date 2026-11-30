// GuideView — a numbered setup guide in place of a pane's content (D-147, onboarding PRD "Guides look and
// behaviour"): "‹ <back title>", the title, the preface, the "As of" line, then steps. A step is a number in a 24 pt
// circle (`accent` with a check once ticked, `border` otherwise; a click ticks it), its text with the vendor's names
// semibold, then one line of controls: "Open <page>", copy buttons (D-129), "Fill in <field>", and on a token step
// the secret paste field with "Save as credential" and the preset name (editable). A required step dims and disables
// the steps after it until ticked. Reusable: the guide, its values and every action come from the caller.

import FlowStore
import SwiftUI

extension DesignTokens.Metrics {
    /// The step number's circle (D-147).
    static let guideStepNumber: CGFloat = DesignTokens.Spacing.sp6
    /// The secret paste field and the credential name field in a guide step.
    static let guideSecretFieldWidth: CGFloat = 240
    static let guideNameFieldWidth: CGFloat = 180
    /// A locked step (behind an unticked required one).
    static let guideLockedOpacity: Double = 0.45
}

struct GuideView: View {
    let guide: Guide
    let values: GuideValues
    let progress: GuideProgress
    let backTitle: String
    let onBack: () -> Void
    let onToggle: (Int) -> Void
    let onFill: (GuideField) -> Void
    let onSaveCredential: (Int, String, CredentialKind, String) async -> ApprovalCredentialSave
    /// Shown above the steps when the guide needs a Public URL and none is set: opens the Funnel guide.
    var prerequisite: (title: String, open: () -> Void)?

    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                TextButton("‹ " + backTitle, density: .dense, action: onBack)
                Text(guide.title)
                    .font(DesignTokens.Typography.flowTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                GuideInlineText(guide.preface, values: values)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(Guide.asOfLine)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let prerequisite {
                    TextButton(prerequisite.title, action: prerequisite.open)
                }
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                    GuideStepView(
                        number: index + 1,
                        step: step,
                        values: values,
                        done: progress.isDone(index),
                        locked: progress.isLocked(index, in: guide),
                        onToggle: { onToggle(index) },
                        onFill: onFill,
                        onOpen: { link in
                            if let url = URL(string: link.url) {
                                openURL(url)
                            }
                        },
                        onSave: { name, kind, secret in await onSaveCredential(index, name, kind, secret) }
                    )
                }
                ForEach(guide.closing, id: \.self) { paragraph in
                    GuideInlineText(paragraph, values: values)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            .padding(DesignTokens.Spacing.sp6)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DesignTokens.Colors.surface)
    }
}

/// Inline Markdown from the guide text: `**bold**` semibold, `` `code` `` monospace, `{port}` / `{host}` filled.
struct GuideInlineText: View {
    let text: String
    let values: GuideValues

    init(_ text: String, values: GuideValues) {
        self.text = text
        self.values = values
    }

    var body: some View {
        Text(Self.attributed(values.fill(text) ?? text))
            .font(DesignTokens.Typography.body)
            .lineSpacing(DesignTokens.Spacing.sp1 / 2)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var result = try? AttributedString(markdown: text, options: options) else {
            return AttributedString(text)
        }
        for run in result.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            if intent.contains(.code) {
                result[run.range].font = DesignTokens.Typography.template
            } else if intent.contains(.stronglyEmphasized) {
                result[run.range].font = DesignTokens.Typography.body.weight(DesignTokens.Typography.weightSemibold)
            }
        }
        return result
    }
}

private struct GuideStepView: View {
    let number: Int
    let step: GuideStep
    let values: GuideValues
    let done: Bool
    let locked: Bool
    let onToggle: () -> Void
    let onFill: (GuideField) -> Void
    let onOpen: (GuideLink) -> Void
    let onSave: (String, CredentialKind, String) async -> ApprovalCredentialSave

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sp3) {
            GuideStepNumber(number: number, done: done, action: onToggle)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                GuideInlineText(step.text, values: values)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                if hasControls {
                    controls
                }
                ForEach(step.copies.filter(\.isMultiline), id: \.label) { copy in
                    GuideCopyControl(copy: copy, values: values)
                }
                if let credential = step.credential {
                    GuideCredentialField(preset: credential, onSave: onSave)
                }
                ForEach(step.notes, id: \.self) { note in
                    GuideInlineText(note, values: values)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, DesignTokens.Spacing.sp2)
        .overlay(alignment: .top) { ShellHairline(axis: .horizontal) }
        .opacity(locked ? DesignTokens.Metrics.guideLockedOpacity : 1)
        .disabled(locked)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(number)")
        .accessibilityValue(locked ? "Locked" : done ? "Done" : "")
    }

    private var hasControls: Bool {
        !step.opens.isEmpty || step.copies.contains { !$0.isMultiline } || !step.fields.isEmpty
    }

    /// "Open <page>", the one-line copies, then "Fill in <field>", on one line (wrapping when narrow).
    private var controls: some View {
        GuideFlowLayout(spacing: DesignTokens.Spacing.sp2) {
            ForEach(step.opens, id: \.url) { link in
                SecondaryButton(link.buttonTitle, density: .dense) { onOpen(link) }
            }
            ForEach(step.copies.filter { !$0.isMultiline }, id: \.label) { copy in
                GuideCopyControl(copy: copy, values: values)
            }
            ForEach(step.fields, id: \.self) { field in
                TextButton(field.buttonTitle) { onFill(field) }
            }
        }
    }
}

private struct GuideStepNumber: View {
    let number: Int
    let done: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if done {
                    Circle().fill(DesignTokens.Colors.accent)
                    Image(systemName: "checkmark")
                        .font(DesignTokens.Typography.subtitle.weight(DesignTokens.Typography.weightSemibold))
                        .foregroundStyle(DesignTokens.Colors.textOnAccent)
                } else {
                    Circle().strokeBorder(DesignTokens.Colors.border, lineWidth: 1.5)
                    Text(String(number))
                        .font(DesignTokens.Typography.subtitle.weight(DesignTokens.Typography.weightSemibold))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            .frame(width: DesignTokens.Metrics.guideStepNumber, height: DesignTokens.Metrics.guideStepNumber)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Step \(number)")
        .accessibilityValue(done ? "Done" : "Not done")
        .accessibilityHint(done ? "Marks the step not done" : "Marks the step done")
    }
}

/// A copy value (D-129): a one-line value shows itself in monospace with "Copy"; the manifest shows only "Copy app
/// manifest". A value that needs the Public URL shows "Set a public URL first" while none is set.
private struct GuideCopyControl: View {
    let copy: GuideCopy
    let values: GuideValues

    var body: some View {
        if let value = values.fill(copy.value) {
            if copy.isMultiline {
                CopyButton(copy.buttonTitle, density: .regular) { CopyJSON.copyToPasteboard(value) }
            } else {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text(value)
                        .font(DesignTokens.Typography.template)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    CopyButton("Copy") { CopyJSON.copyToPasteboard(value) }
                        .accessibilityLabel("Copy " + copy.label)
                }
            }
        } else {
            Text(GuideValues.missingHost)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.warning)
        }
    }
}

/// The secret paste field (D-147): masked, never read back; "Save as credential" hands it over and clears it, then
/// "Saved as `name`" with the D-129 check.
private struct GuideCredentialField: View {
    let preset: GuideCredential
    let onSave: (String, CredentialKind, String) async -> ApprovalCredentialSave

    @State private var secret = ""
    @State private var name: String
    @State private var busy = false
    @State private var savedName: String?
    @State private var message: String?

    init(preset: GuideCredential, onSave: @escaping (String, CredentialKind, String) async -> ApprovalCredentialSave) {
        self.preset = preset
        self.onSave = onSave
        _name = State(initialValue: preset.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                SecretFieldInput(text: $secret, label: "Paste the value")
                    .frame(width: DesignTokens.Metrics.guideSecretFieldWidth)
                SecondaryButton("Save as credential", density: .dense) { save() }
                    .disabled(secret.isEmpty || busy)
                FieldTextInput(text: $name, accessibilityName: "Credential name", monospaced: true)
                    .frame(width: DesignTokens.Metrics.guideNameFieldWidth)
            }
            if let savedName {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Image(systemName: "checkmark").foregroundStyle(DesignTokens.Colors.success)
                    Text("Saved as \(Text(savedName).font(DesignTokens.Typography.template))")
                }
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if let message {
                Text(message)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { secret = "" }
    }

    private func save() {
        guard !busy, !secret.isEmpty else { return }
        busy = true
        let value = secret
        secret = ""
        let chosen = name.trimmingCharacters(in: .whitespaces)
        Task {
            let result = await onSave(chosen, preset.kind, value)
            busy = false
            switch result {
            case .saved:
                savedName = chosen
                message = nil
            case let .refused(line):
                savedName = nil
                message = line
            }
        }
    }
}

/// Lays its children out left to right, wrapping to a new line when the width runs out.
struct GuideFlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

#Preview("Guide") {
    ControlPreviewPair {
        GuideView(
            guide: ApprovalGuides.slackApprovals,
            values: GuideValues(publicURL: "https://studio-mac.example-tailnet.ts.net", port: 8645),
            progress: GuideProgress(done: [0, 1]),
            backTitle: "Approval channels",
            onBack: {},
            onToggle: { _ in },
            onFill: { _ in },
            onSaveCredential: { _, _, _, _ in .saved }
        )
        .frame(width: 600, height: 700)
    }
}
