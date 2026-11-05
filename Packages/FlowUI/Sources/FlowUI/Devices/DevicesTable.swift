// DevicesTable — the Devices table (DESIGN §10, mockup 04): Name · Room · Type · Capabilities · Reachable ·
// Last value · Last seen, sortable, live, row click selects (the detail panel opens beside it).

import DeviceKit
import SwiftUI

/// One table row: precomputed sort keys so `Table` can sort by key path.
struct DeviceRow: Identifiable, Hashable {
    let device: Device
    var id: DeviceID {
        device.id
    }

    var name: String {
        device.name
    }

    var room: String {
        DeviceTableListing.roomName(of: device)
    }

    var typeName: String {
        DeviceLabels.typeName(device.type)
    }

    var capabilityCount: Int {
        device.capabilities.count
    }

    var reachableKey: Int {
        device.reachable ? 1 : 0
    }

    var valueText: String {
        DeviceValueFormatter.summary(of: device)
    }

    var seenKey: Double {
        device.lastSeen?.timeIntervalSince1970 ?? 0
    }
}

/// The pure part of the Capabilities cell (D-79): how many capability chips a row may show, which ones, the "+N"
/// value and the tooltip. No SwiftUI, so it is tested directly.
enum CapabilityChipPlan: Equatable {
    /// At most three capability chips; the "Unmapped" chip takes the third slot when present.
    static func maxVisible(unmapped: Bool) -> Int {
        unmapped ? 2 : 3
    }

    /// The labels shown for `visible` chips (clamped to what exists and to the maximum) and the "+N" value
    /// (0 means no "+N" chip). Order is the device's own order, the same as the detail panel.
    static func plan(names: [String], unmapped: Bool, visible: Int) -> (shown: [String], overflow: Int) {
        let count = max(0, min(visible, names.count, maxVisible(unmapped: unmapped)))
        return (Array(names.prefix(count)), names.count - count)
    }

    /// The distinct visible-chip counts to try, widest first: 3 (or 2 with "Unmapped"), …, 0 (only "+N").
    static func candidates(mappedCount: Int, unmapped: Bool) -> [Int] {
        Array((0 ... min(mappedCount, maxVisible(unmapped: unmapped))).reversed())
    }

    /// The tooltip: every capability in device order, unmapped characteristics as "Unmapped" (once).
    static func tooltip(for capabilities: [Capability]) -> String {
        var parts: [String] = []
        var sawUnmapped = false
        for capability in capabilities {
            if case .custom = capability {
                if !sawUnmapped {
                    parts.append("Unmapped")
                }
                sawUnmapped = true
            } else {
                parts.append(DeviceLabels.name(of: capability))
            }
        }
        return parts.joined(separator: ", ")
    }
}

/// The capability chips of a row (D-79): never truncated; as many as fit (at most three), then one "+N" chip.
/// The "Unmapped" warning chip is always shown in full and outranks the third capability chip.
struct CapabilityChips: View {
    let capabilities: [Capability]

    private var unmapped: Bool {
        capabilities.contains {
            if case .custom = $0 {
                true
            } else {
                false
            }
        }
    }

    private var names: [String] {
        capabilities.compactMap {
            if case .custom = $0 {
                nil
            } else {
                DeviceLabels.name(of: $0)
            }
        }
    }

    var body: some View {
        let names = names
        let unmapped = unmapped
        ViewThatFits(in: .horizontal) {
            ForEach(
                CapabilityChipPlan.candidates(mappedCount: names.count, unmapped: unmapped),
                id: \.self
            ) { visible in
                row(CapabilityChipPlan.plan(names: names, unmapped: unmapped, visible: visible), unmapped: unmapped)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(CapabilityChipPlan.tooltip(for: capabilities))
    }

    private func row(_ plan: (shown: [String], overflow: Int), unmapped: Bool) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            ForEach(plan.shown, id: \.self) { name in
                Chip(name).fixedSize()
            }
            if plan.overflow > 0 {
                Chip("+\(plan.overflow)").fixedSize()
            }
            if unmapped {
                Chip("Unmapped", style: .warning).fixedSize()
            }
        }
        .fixedSize()
    }
}

/// Capabilities column widths (D-79): the minimum fits two typical chips ("On / off", "Brightness") and "+N".
private enum CapabilityColumn {
    static let minWidth: CGFloat = 200
    static let idealWidth: CGFloat = 300
    static let maxWidth: CGFloat = 480
}

struct DevicesTable: View {
    @Bindable var devices: DevicesModel
    @State private var sortOrder = [KeyPathComparator(\DeviceRow.name)]

    private var rows: [DeviceRow] {
        devices.visibleDevices.map(DeviceRow.init)
    }

    var body: some View {
        Table(rows, selection: $devices.selectedID, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { row in
                Text(row.name)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
            }
            .width(min: 140, ideal: 200)
            TableColumn("Room", value: \.room) { row in
                cellText(row.room)
            }
            .width(min: 90, ideal: 130)
            TableColumn("Type", value: \.typeName) { row in
                cellText(row.typeName)
            }
            .width(min: 80, ideal: 110)
            TableColumn("Capabilities", value: \.capabilityCount) { row in
                CapabilityChips(capabilities: row.device.capabilities)
            }
            .width(min: CapabilityColumn.minWidth, ideal: CapabilityColumn.idealWidth, max: CapabilityColumn.maxWidth)
            TableColumn("Reachable", value: \.reachableKey) { row in
                StatusDot(row.device.reachable ? .ok : .error)
                    .accessibilityLabel(row.device.reachable ? "Reachable" : "Unreachable")
            }
            .width(min: 70, ideal: 80)
            TableColumn("Last value", value: \.valueText) { row in
                cellText(row.valueText)
            }
            .width(min: 100, ideal: 140)
            TableColumn("Last seen", value: \.seenKey) { row in
                cellText(DeviceValueFormatter.relative(row.device.lastSeen, now: devices.now))
            }
            .width(min: 90, ideal: 110)
        }
        .onChange(of: sortOrder) { _, order in
            guard let first = order.first, let column = Self.column(for: first.keyPath) else { return }
            devices.sortColumn = column
            devices.sortAscending = first.order == .forward
        }
        .overlay {
            if rows.isEmpty {
                emptyState
            }
        }
        .accessibilityLabel("Devices")
    }

    private func cellText(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private var emptyState: some View {
        switch devices.loadState {
        case .idle, .waitingForRuntime:
            SectionPlaceholder(symbol: "hourglass", title: "Starting…", message: "Waiting for HomeKit.")
        case .loaded, .failed:
            if devices.devices.isEmpty {
                SectionPlaceholder(
                    symbol: "lightbulb", title: "No devices",
                    message: "Pair accessories in Apple Home; they appear here when HomeKit syncs."
                )
            } else {
                SectionPlaceholder(
                    symbol: "magnifyingglass", title: "No matches", message: "No device matches the search and filters."
                )
            }
        }
    }

    static func column(for keyPath: PartialKeyPath<DeviceRow>) -> DeviceSortColumn? {
        switch keyPath {
        case \DeviceRow.name: .name
        case \DeviceRow.room: .room
        case \DeviceRow.typeName: .type
        case \DeviceRow.capabilityCount: .capabilities
        case \DeviceRow.reachableKey: .reachable
        case \DeviceRow.valueText: .lastValue
        case \DeviceRow.seenKey: .lastSeen
        default: nil
        }
    }
}

#Preview("Capability chips") {
    let light: [Capability] = [.onOff, .brightness, .colorTemperature, .colorHSB, .custom("vendor.x")]
    let lock: [Capability] = [.lock, .battery, .custom("vendor.y")]
    ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
            ForEach([320, 240, 170], id: \.self) { width in
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                    CapabilityChips(capabilities: light)
                    CapabilityChips(capabilities: lock)
                    CapabilityChips(capabilities: [.onOff, .brightness])
                }
                .frame(width: CGFloat(width), alignment: .leading)
            }
        }
    }
}
