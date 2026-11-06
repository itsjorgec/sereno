// DevicePageSide — the device page's side column (D-85, mockup 05 "Chosen design" `.pg-side`): Used in Flows, each
// row opening that Flow, and Details (manufacturer, model and firmware where known, the device ID in monospace and
// copy). Beside the card at full width, side by side under it below `Metrics.devicesNarrowWidth`.

import DeviceKit
import FlowEngine
import SwiftUI

/// The Flows that use the device (trigger or action); "Not used in any Flow yet." with Create Flow when none do.
struct DeviceUsedInFlows: View {
    let device: Device
    let uses: [DeviceFlowUse]
    let runs: [FlowID: FlowRunSummary]
    let onOpen: (FlowID) -> Void
    let onCreateFlow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Used in Flows") {
                if !uses.isEmpty {
                    Text("\(uses.count)")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .monospacedDigit()
                }
            }
            if uses.isEmpty {
                Text("Not used in any Flow yet.")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                TextButton("Create Flow from this device", systemImage: "plus", action: onCreateFlow)
            } else {
                ForEach(uses) { use in
                    row(use)
                }
            }
        }
    }

    private func row(_ use: DeviceFlowUse) -> some View {
        let summary = use.summary(on: device)
        return Button { onOpen(use.flowID) } label: {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                FlowStatusDot(dot: runs[use.flowID]?.dot ?? .never)
                VStack(alignment: .leading, spacing: 0) {
                    Text(use.name)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(use.enabled ? DesignTokens.Colors.textPrimary : DesignTokens.Colors
                            .textSecondary)
                        .lineLimit(1)
                    Text(summary)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, DesignTokens.Spacing.sp1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(use.name)")
        .accessibilityLabel("\(use.name), \(summary)")
        .accessibilityHint("Opens the Flow")
    }
}

/// Room, Type, Last seen, then Manufacturer, Model and Firmware where the backend reported them (no row otherwise),
/// and the device ID (monospace, copy); an other accessory adds "Copy accessory details".
struct DevicePageDetails: View {
    let device: Device
    let now: Date
    let isOtherAccessory: Bool
    let onCopyID: () -> Void
    let onCopyAccessory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Details")
            line("Room", device.room?.isEmpty == false ? device.room ?? "" : DeviceTableListing.noRoom)
            line(
                "Type",
                isOtherAccessory || device.type == .unknown ? "Unknown type" : DeviceLabels.typeName(device.type)
            )
            line("Last seen", DeviceValueFormatter.relative(device.lastSeen, now: now))
            ForEach(DevicePageLayout.hardwareRows(of: device)) { row in
                hardwareLine(row)
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                label("Device ID")
                Text(device.id.rawValue)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM).monospaced())
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .accessibilityLabel("Device ID \(device.id.rawValue)")
                IconButton(systemImage: "doc.on.doc", label: "Copy device ID", density: .dense, action: onCopyID)
            }
            if isOtherAccessory {
                VStack(alignment: .leading, spacing: 0) {
                    TextButton("Copy accessory details", action: onCopyAccessory)
                    Text("Types and names only, no values. Paste it into a request for a standard capability.")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, DesignTokens.Spacing.sp2)
            }
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            label(title)
            Text(value)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// Selectable, since a model or firmware string is what people paste into a support request.
    private func hardwareLine(_ row: DevicePageDetailRow) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            label(row.title)
            Text(row.value)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(row.value)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(width: DesignTokens.Metrics.DevicePage.detailsLabelWidth, alignment: .leading)
    }
}
