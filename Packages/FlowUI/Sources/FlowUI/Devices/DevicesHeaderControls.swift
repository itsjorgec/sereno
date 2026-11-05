// DevicesHeaderControls — the Devices header's own controls beside the D-78 popups: the "N unreachable" chip
// (D-82), which filters to the unreachable devices and shortens to the glyph and N in the narrow layout.

import SwiftUI

/// "⚠ 2 unreachable": a toggle in `danger`, shown only while N is above zero (D-82).
struct UnreachableChip: View {
    let count: Int
    let isOn: Bool
    /// The narrow layout: the glyph and N only.
    let short: Bool
    let action: () -> Void

    static func label(count: Int, short: Bool) -> String {
        short ? "\(count)" : "\(count) unreachable"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(Self.label(count: count, short: short))
                    .monospacedDigit()
            }
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.danger)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: DesignTokens.Metrics.denseControlHeight)
            .background(DesignTokens.Colors.dangerSoft, in: Capsule())
            .overlay(Capsule().strokeBorder(
                isOn ? DesignTokens.Colors.danger : .clear, lineWidth: DesignTokens.Metrics.hairline
            ))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(isOn ? "Show all devices" : "Show only unreachable devices")
        .accessibilityLabel(Self.label(count: count, short: false))
        .accessibilityHint(isOn ? "Shows all devices" : "Shows only unreachable devices")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

#Preview("Unreachable chip") {
    ControlPreviewPair {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            UnreachableChip(count: 2, isOn: false, short: false) {}
            UnreachableChip(count: 2, isOn: true, short: false) {}
            UnreachableChip(count: 2, isOn: false, short: true) {}
        }
    }
}
