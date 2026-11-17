// InspectorProblemViews — how a problem is drawn (D-137, D-138): one line under its field, the thin top line for a
// problem with no field ("Show on canvas ›", "Jump to first ›"), and the HTTP Request header's "2 problems" pill
// with its list. Each problem is drawn by exactly one of these; the DEBUG probe lets a hosted test count them.

import FlowEngine
import SwiftUI

#if DEBUG
    /// How many times each problem is on screen now, by `InspectorProblem.id` (hosted tests).
    @MainActor
    enum InspectorProblemProbe {
        static var shown: [String: Int] = [:]
        static var texts: [String: Int] = [:]

        static func reset() {
            shown = [:]
            texts = [:]
        }
    }
#endif

extension InspectorProblem.Severity {
    var color: Color {
        switch self {
        case .error: DesignTokens.Colors.danger
        case .warning: DesignTokens.Colors.warning
        case .note: DesignTokens.Colors.textSecondary
        }
    }

    var soft: Color {
        switch self {
        case .error: DesignTokens.Colors.dangerSoft
        case .warning: DesignTokens.Colors.warningSoft
        case .note: DesignTokens.Colors.surfaceSunken
        }
    }

    var symbol: String {
        switch self {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .note: "arrow.triangle.branch"
        }
    }

    var spoken: String {
        switch self {
        case .error: "Error"
        case .warning: "Warning"
        case .note: "Note"
        }
    }
}

/// One problem's sentence, under its field or in a list.
struct InspectorProblemText: View {
    let problem: InspectorProblem
    var showsSymbol = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
            if showsSymbol {
                Image(systemName: problem.severity.symbol)
            }
            Text(problem.text)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(problem.severity.color)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(problem.severity.spoken): \(problem.text)")
        #if DEBUG
            .onAppear {
                InspectorProblemProbe.shown[problem.id, default: 0] += 1
                InspectorProblemProbe.texts[problem.text, default: 0] += 1
            }
            .onDisappear {
                InspectorProblemProbe.shown[problem.id, default: 1] -= 1
                InspectorProblemProbe.texts[problem.text, default: 1] -= 1
            }
        #endif
    }
}

/// The lines under one row (D-137).
struct InspectorFieldProblems: View {
    let problems: [InspectorProblem]

    var body: some View {
        if !problems.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                ForEach(problems) { InspectorProblemText(problem: $0) }
            }
        }
    }
}

/// The thin top line (D-137): the problems with no field, each with "Show on canvas ›" when the canvas is where
/// to fix it, and "Jump to first ›" while a field problem is scrolled out of view.
struct InspectorTopLine: View {
    let problems: InspectorProblems
    let showsJump: Bool
    let onJump: () -> Void
    let onShowOnCanvas: () -> Void

    var body: some View {
        let fieldless = problems.fieldless
        if !fieldless.isEmpty || showsJump {
            let severity = (fieldless.map(\.severity) + (showsJump ? problems.onFields.map(\.severity) : [])).min()
                ?? .warning
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                ForEach(fieldless) { problem in
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                        InspectorProblemText(problem: problem, showsSymbol: true)
                        Spacer(minLength: 0)
                        if problem.showsOnCanvas {
                            linkButton("Show on canvas \u{203A}", action: onShowOnCanvas)
                        }
                    }
                }
                if showsJump {
                    HStack {
                        Spacer(minLength: 0)
                        linkButton("Jump to first \u{203A}", action: onJump)
                            .accessibilityHint("Scrolls to the first field with a problem")
                    }
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .padding(.vertical, DesignTokens.Spacing.sp1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(severity.soft, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        }
    }

    private func linkButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize()
    }
}

/// The HTTP Request header's problem count (D-138): a small pill; a click lists the problems, "Jump ›" for a field
/// problem and "Show on canvas ›" for a graph problem.
struct ProblemsPill: View {
    let problems: InspectorProblems
    let onJump: (String) -> Void
    let onShowOnCanvas: () -> Void
    @State private var isPresented = false

    var body: some View {
        if !problems.isEmpty {
            let color = problems.hasError ? DesignTokens.Colors.danger : DesignTokens.Colors.warning
            Button { isPresented = true } label: {
                Text(problems.pillTitle)
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightMedium
                    ))
                    .foregroundStyle(color)
                    .padding(.horizontal, DesignTokens.Spacing.sp2)
                    .padding(.vertical, DesignTokens.Spacing.sp1 / 2)
                    .background(
                        problems.hasError ? DesignTokens.Colors.dangerSoft : DesignTokens.Colors.warningSoft,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(problems.pillTitle)
            .accessibilityHint("Lists the problems")
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                list
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            ForEach(problems.problems) { problem in
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                    VStack(alignment: .leading, spacing: 0) {
                        // The list is a second view of the same problems, not a second message: it names the field.
                        Text(problem.text)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let key = problem.fieldKey, let label = Self.label(of: key) {
                            Text(label)
                                .font(DesignTokens.Typography.subtitle)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                        }
                    }
                    Spacer(minLength: DesignTokens.Spacing.sp2)
                    if let key = problem.fieldKey {
                        link("Jump \u{203A}") { onJump(key) }
                    } else if problem.showsOnCanvas {
                        link("Show on canvas \u{203A}", action: onShowOnCanvas)
                    }
                }
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(width: DesignTokens.Metrics.inspectorProblemsWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Problems")
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            isPresented = false
            action()
        } label: {
            Text(title)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.accent)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    static func label(of key: String) -> String? {
        ActionSchemas.fields(for: .httpRequest).first { $0.writtenKeys.contains(key) }?.label
            ?? InspectorProblems.commonLabels[key]
    }
}

#Preview("Problems") {
    let flow = Flow(slug: "f", name: "F", actions: [
        Action(slug: "start", type: .webhook, name: "Hook", config: ["path": "x"]),
        Action(slug: "web", type: .httpRequest, name: "Web"),
    ])
    let problems = InspectorProblems(issues: flow.validate(), action: "web", type: .httpRequest, config: [:])
    return ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            InspectorTopLine(problems: problems, showsJump: true, onJump: {}, onShowOnCanvas: {})
            ProblemsPill(problems: problems, onJump: { _ in }, onShowOnCanvas: {})
            InspectorFieldProblems(problems: problems.onFields)
        }
        .frame(width: DesignTokens.Metrics.inspectorWidth)
    }
}
