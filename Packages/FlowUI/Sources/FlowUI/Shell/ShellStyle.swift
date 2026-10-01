import SwiftUI

/// A one-token-wide divider between shell regions (DESIGN §2.5).
struct ShellHairline: View {
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(DesignTokens.Colors.border)
            .frame(
                width: axis == .vertical ? DesignTokens.Metrics.hairline : nil,
                height: axis == .horizontal ? DesignTokens.Metrics.hairline : nil
            )
    }
}

#Preview("Shell controls") {
    @Previewable @State var isOn = true
    VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
        HStack {
            PrimaryButton("Run") {}
            SecondaryButton("Test") {}
            TextButton("Copy JSON") {}
            IconButton(systemImage: "plus", label: "Add") {}
        }
        AccentSwitch("Enabled", isOn: $isOn)
        HStack {
            Chip("lights")
            Chip("night", style: .accent)
        }
        ShellHairline()
    }
    .padding(DesignTokens.Spacing.sp6)
    .background(DesignTokens.Colors.surface)
}
