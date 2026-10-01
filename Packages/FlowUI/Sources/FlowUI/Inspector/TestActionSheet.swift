// TestActionSheet (#24) — the optional confirmation before "Test this action": which run's input is used, Run
// or Cancel. Shown from the footer only on ⌥-click or when no run exists; a plain click tests at once.

import FlowEngine
import SwiftUI

struct TestActionSheet: View {
    let actionName: String
    let run: SampleRunInfo?
    /// `true` for Run, `false` for Cancel.
    let onFinish: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("Test \u{201C}\(actionName)\u{201D}")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(TestInputDescription.text(for: run))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("The action runs for real once: devices are written, requests are sent. Nothing is recorded as a run.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer(minLength: 0)
                SecondaryButton("Cancel") { onFinish(false) }
                    .keyboardShortcut(.cancelAction)
                PrimaryButton("Run") { onFinish(true) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surface)
    }
}

#Preview("Test action sheet") {
    VStack(spacing: DesignTokens.Spacing.sp4) {
        TestActionSheet(
            actionName: "Fetch weather",
            run: SampleRunInfo(runID: RunID(), startedAt: Date(), triggerName: "Motion")
        ) { _ in }
        TestActionSheet(actionName: "Fetch weather", run: nil) { _ in }
    }
}
