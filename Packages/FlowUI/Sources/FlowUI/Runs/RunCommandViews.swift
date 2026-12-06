// RunCommandViews — the Run Command lines of the Event pane and the inspector's test result (D-167): the summary
// line and the stderr tail in an "Error output" disclosure.

import SwiftUI

/// The stderr tail, collapsed under "Error output" (D-167).
struct RunCommandErrorOutput: View {
    let title: String
    let text: String
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Text(text)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }
}

/// A monospace line under or over the JSON tree ("ookla_speedtest · exit 0 · 31.2 s", "Ran: …").
struct RunCommandLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Run Command lines") {
    ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            RunCommandLine(text: "ookla_speedtest · exit 0 · 31.2 s")
            RunCommandErrorOutput(title: "Error output (last 8 KB)", text: "warning: retrying the server list")
        }
        .frame(width: DesignTokens.Metrics.inspectorWidth)
    }
}
