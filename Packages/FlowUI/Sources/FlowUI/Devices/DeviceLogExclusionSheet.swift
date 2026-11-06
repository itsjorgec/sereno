// DeviceLogExclusionSheet — the confirmation "Leave out of the device event log…" opens on the device page (D-85).
// The exclusion is one setting for the capability on every device (ADR 0030 §4) while the menu sits on one
// device's row, so the sheet says so. ⎋ cancels once, ↩ confirms once (`DevicesModel.confirmLogExclusion` clears
// the prompt before it writes).

import SwiftUI

struct DeviceLogExclusionSheet: View {
    let capabilityName: String
    let deviceName: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text(DeviceLogExclusionWording.title(capabilityName))
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(DeviceLogExclusionWording.message(capabilityName, device: deviceName))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer(minLength: 0)
                SecondaryButton("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                PrimaryButton(DeviceLogExclusionWording.confirm, action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, DesignTokens.Spacing.sp1)
        }
        .accessibilityElement(children: .contain)
    }
}

#Preview("Leave out of the device event log") {
    ControlPreviewPair {
        DeviceLogExclusionSheet(
            capabilityName: "Brightness", deviceName: "Dining Lights", onConfirm: {}, onCancel: {}
        )
        .padding(DesignTokens.Spacing.sp4)
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surfaceRaised)
    }
}
