// SectionPlaceholder — the main area for sections that arrive in wave 2 (Devices #27, Data #29, Credentials #32,
// Settings #30) and the drawer's body (#21).

import SwiftUI

/// A centred title and message in the section's place (mockup 04 `.canvas-placeholder` look).
struct SectionPlaceholder: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: symbol)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXL * 2))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .padding(.bottom, DesignTokens.Spacing.sp2)
                .accessibilityHidden(true)
            Text(title)
                .font(DesignTokens.Typography.flowTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(message)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(DesignTokens.Spacing.sp6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
    }

    /// The placeholder for a sidebar section.
    init(section: AppSection) {
        symbol = section.symbol
        title = section.label
        message = "\(section.label) arrives in wave 2."
    }

    init(symbol: String, title: String, message: String) {
        self.symbol = symbol
        self.title = title
        self.message = message
    }
}

#Preview("Section placeholder") {
    SectionPlaceholder(section: .devices)
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height)
}
