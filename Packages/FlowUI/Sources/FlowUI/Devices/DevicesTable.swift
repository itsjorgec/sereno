// DevicesTable — the Devices table (DESIGN §10, mockup 05 option A, D-80): Name (type glyph, then name) · Room ·
// Type · Controls · Readings · Last seen, sortable, live; a row click (a reading included) selects the device and
// opens the detail panel beside it. The table never writes to a device (D-81).

import DeviceKit
import SwiftUI

/// One table row. `Table` only reports which column header was clicked; `DeviceTableListing` does the sorting, so
/// the Controls and Readings keys are column markers, not values.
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

    var controlsKey: Int {
        0
    }

    var readingsKey: Int {
        0
    }

    var seenKey: Double {
        device.lastSeen?.timeIntervalSince1970 ?? 0
    }
}

struct DevicesTable: View {
    @Bindable var devices: DevicesModel

    private var rows: [DeviceRow] {
        devices.visibleDevices.map(DeviceRow.init)
    }

    /// The header's sort indicator follows the model, so a sort set elsewhere (the Capability filter) shows.
    private var sortOrder: Binding<[KeyPathComparator<DeviceRow>]> {
        Binding(
            get: { [Self.comparator(for: devices.sortColumn, ascending: devices.sortAscending)] },
            set: { order in
                guard let first = order.first, let column = Self.column(for: first.keyPath) else { return }
                devices.sortColumn = column
                devices.sortAscending = first.order == .forward
            }
        )
    }

    var body: some View {
        Table(rows, selection: $devices.selectedID, sortOrder: sortOrder) {
            TableColumn("Name", value: \.name) { row in
                NameCell(device: row.device)
            }
            .width(min: Columns.nameMin, ideal: Columns.nameIdeal)
            TableColumn("Room", value: \.room) { row in
                cellText(row.room)
            }
            .width(min: Columns.roomMin, ideal: Columns.roomIdeal)
            TableColumn("Type", value: \.typeName) { row in
                cellText(row.typeName)
            }
            .width(min: Columns.typeMin, ideal: Columns.typeIdeal)
            TableColumn("Controls", value: \.controlsKey) { row in
                ReadingCellView(cell: DeviceReadings.controls(of: row.device))
            }
            .width(min: Columns.controlsMin, ideal: Columns.controlsIdeal)
            TableColumn("Readings", value: \.readingsKey) { row in
                ReadingCellView(cell: DeviceReadings.readings(of: row.device))
            }
            .width(min: Columns.readingsMin, ideal: Columns.readingsIdeal)
            TableColumn("Last seen", value: \.seenKey) { row in
                cellText(DeviceValueFormatter.relative(row.device.lastSeen, now: devices.now))
            }
            .width(min: Columns.lastSeenMin, ideal: Columns.lastSeenIdeal)
        }
        .overlay {
            if rows.isEmpty {
                emptyState
            }
        }
        .accessibilityLabel("Devices")
    }

    private typealias Columns = DesignTokens.Metrics.DeviceColumns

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
        case \DeviceRow.controlsKey: .controls
        case \DeviceRow.readingsKey: .readings
        case \DeviceRow.seenKey: .lastSeen
        default: nil
        }
    }

    static func comparator(for column: DeviceSortColumn, ascending: Bool) -> KeyPathComparator<DeviceRow> {
        let order: SortOrder = ascending ? .forward : .reverse
        return switch column {
        case .name: KeyPathComparator(\DeviceRow.name, order: order)
        case .room: KeyPathComparator(\DeviceRow.room, order: order)
        case .type: KeyPathComparator(\DeviceRow.typeName, order: order)
        case .controls: KeyPathComparator(\DeviceRow.controlsKey, order: order)
        case .readings: KeyPathComparator(\DeviceRow.readingsKey, order: order)
        case .lastSeen: KeyPathComparator(\DeviceRow.seenKey, order: order)
        }
    }
}

/// The Name cell: the type's glyph (named in the tooltip), then the device's name (D-80).
struct NameCell: View {
    let device: Device

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: DeviceLabels.symbol(for: device.type))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Spacing.sp4)
                .help(DeviceLabels.typeName(device.type))
                .accessibilityHidden(true)
            Text(device.name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
        }
    }
}

#Preview("Devices table") {
    DevicesTable(devices: DevicesPreview.model())
        .frame(
            width: DesignTokens.Metrics.minimumWindow.width * 1.3,
            height: DesignTokens.Metrics.minimumWindow.height
        )
}
