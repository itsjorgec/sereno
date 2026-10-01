// DeviceDetailPanel — the right-hand panel of the Devices view (DESIGN §10, mockup 04): header, unreachable
// warning, device id with copy, one row per capability (value + manual control), and "Create Flow from this
// device". It is part of the Devices view's own layout, never a `.sheet` (PLAN slice-4: a sheet over a live
// `Table` dismissed itself when the table re-rendered).

import DeviceKit
import SwiftUI

struct DeviceDetailPanel: View {
    @Bindable var devices: DevicesModel
    let device: Device
    let onCopyID: () -> Void
    let onCreateFlow: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(DesignTokens.Spacing.sp3)
            DesignTokens.Colors.border.frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                    if !device.reachable {
                        unreachableBanner
                    }
                    idRow
                    SectionHeader("Capabilities") {
                        Text("\(device.capabilities.count)")
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                    VStack(spacing: 0) {
                        ForEach(device.capabilities, id: \.stringValue) { capability in
                            CapabilityRow(devices: devices, device: device, capability: capability)
                            if capability != device.capabilities.last {
                                DesignTokens.Colors.border.frame(height: 1)
                            }
                        }
                    }
                }
                .padding(DesignTokens.Spacing.sp3)
            }
            DesignTokens.Colors.border.frame(height: 1)
            SecondaryButton("Create Flow from this device", systemImage: "plus.circle", action: onCreateFlow)
                .frame(maxWidth: .infinity)
                .padding(DesignTokens.Spacing.sp3)
        }
        .background(DesignTokens.Colors.surfaceRaised)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: DeviceLabels.symbol(for: device.type))
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsLG))
                .foregroundStyle(DesignTokens.Colors.catDevice)
                .frame(width: 30, height: 30)
                .background(DesignTokens.Colors.catDevice.opacity(0.16), in: RoundedRectangle(
                    cornerRadius: DesignTokens.Radius.control
                ))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(DesignTokens.Typography.panelTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text([device.room, DeviceLabels.typeName(device.type)].compactMap(\.self).joined(separator: " · "))
                    StatusDot(device.reachable ? .ok : .error, size: 7)
                    Text(device.reachable ? "Reachable" : "Unreachable")
                }
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            IconButton(systemImage: "xmark", label: "Close device panel", density: .dense) {
                devices.selectedID = nil
            }
        }
    }

    private var unreachableBanner: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: "exclamationmark.triangle")
            Text("Unreachable. Last seen \(DeviceValueFormatter.relative(device.lastSeen, now: devices.now)).")
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(DesignTokens.Colors.danger)
        .padding(DesignTokens.Spacing.sp2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignTokens.Colors.dangerSoft, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .accessibilityElement(children: .combine)
    }

    private var idRow: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(device.id.rawValue)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM).monospaced())
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            IconButton(systemImage: "doc.on.doc", label: "Copy device ID", density: .dense, action: onCopyID)
        }
    }
}
