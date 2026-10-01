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

/// The capability chips of a row: up to three, "+N" for the rest, one warning chip for unmapped characteristics.
struct CapabilityChips: View {
    let capabilities: [Capability]
    var limit = 3

    private var unmapped: Bool {
        capabilities.contains {
            if case .custom = $0 {
                true
            } else {
                false
            }
        }
    }

    private var mapped: [Capability] {
        capabilities.filter {
            if case .custom = $0 {
                false
            } else {
                true
            }
        }
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            ForEach(Array(mapped.prefix(limit)), id: \.stringValue) { capability in
                Chip(DeviceLabels.name(of: capability))
            }
            if mapped.count > limit {
                Chip("+\(mapped.count - limit)")
            }
            if unmapped {
                Chip("Unmapped", style: .warning)
            }
        }
    }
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
            .width(min: 160, ideal: 260)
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
