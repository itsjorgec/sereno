// HelpOverlay — the DESIGN §7 keyboard map as a two-column sheet (component #25). Opened by `?` when no field is
// editing and by Help › Keyboard Shortcuts; ⎋ or Done closes it.

import SwiftUI

struct HelpOverlay: View {
    let onClose: () -> Void

    var body: some View {
        let columns = KeyboardMap.columns
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
            HStack {
                Text("Keyboard shortcuts")
                    .font(DesignTokens.Typography.panelTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Spacer(minLength: 0)
                Button("Done", action: onClose)
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sp7) {
                column(columns.left)
                column(columns.right)
            }
        }
        .padding(DesignTokens.Spacing.sp6)
        .frame(width: DesignTokens.Metrics.paletteWidth * 1.5)
        .background(DesignTokens.Colors.surfaceRaised)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard shortcuts")
    }

    private func column(_ entries: [KeyboardMap.Entry]) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            ForEach(entries, id: \.action) { entry in
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp3) {
                    Text(entry.keys)
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .frame(width: DesignTokens.Spacing.sp8 * 3, alignment: .leading)
                    Text(entry.action)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

#Preview("Help overlay") {
    HelpOverlay(onClose: {})
}
