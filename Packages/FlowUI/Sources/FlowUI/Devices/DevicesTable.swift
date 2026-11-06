// DevicesTable — the Devices table (DESIGN §10, mockup 05 option A, D-80): Name (type glyph, then name) · Room ·
// Type · Controls · Readings · Last seen, sortable, live. An unreachable row says so in Last seen (D-82); below
// 1 100 pt the Type column leaves. A click on a row (or ↩) opens the device's page in place of the table; a click
// on one reading opens it on that capability (D-81, D-85). Accessories of type unknown with nothing standard close the
// table under "Other accessories" (D-84).
// The table never writes to a device (D-81).

import DeviceKit
import SwiftUI

struct DevicesTable: View {
    @Bindable var devices: DevicesModel

    /// The table body, then the closing "Other accessories" group (D-84).
    private var groups: (main: [DeviceRow], other: [DeviceRow]) {
        let groups = devices.visibleGroups
        return (groups.main.map(DeviceRow.init), groups.other.map(DeviceRow.init))
    }

    /// The table's selection; the group header selects no device. While a page is open the hidden table never
    /// moves the selection (the page's device is the selected row).
    private var selection: Binding<DeviceRowID?> {
        Binding(
            get: { devices.selectedID.map(DeviceRowID.device) },
            set: { id in
                guard devices.openedID == nil else { return }
                if case let .device(deviceID) = id {
                    devices.selectedID = deviceID
                } else {
                    devices.selectedID = nil
                }
            }
        )
    }

    /// The header's sort indicator follows the model, so a sort set outside the header shows.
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
        let groups = groups
        Table(of: DeviceRow.self, selection: selection, sortOrder: sortOrder) {
            columns
        } rows: {
            ForEach(groups.main) { row in
                TableRow(row)
            }
            if !groups.other.isEmpty {
                // A closing disclosure row rather than a `Section`: it collapses, keeps ↑ ↓ selection and → ←
                // to open and close, and sorts with the table while staying last (D-84).
                DisclosureTableRow(
                    DeviceRow(otherAccessories: groups.other.count),
                    isExpanded: $devices.otherAccessoriesExpanded
                ) {
                    ForEach(groups.other) { row in
                        TableRow(row)
                    }
                }
            }
        }
        .contextMenu(forSelectionType: DeviceRowID.self, menu: { _ in EmptyView() }, primaryAction: { ids in
            // A click (or ↩) on a device row opens its page at the top (D-85).
            if case let .device(id)? = ids.first {
                devices.open(id)
            }
        })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { devices.tableWidth = $0 }
        .overlay {
            if groups.main.isEmpty, groups.other.isEmpty {
                emptyState
            }
        }
        .accessibilityLabel("Devices")
    }

    @TableColumnBuilder<DeviceRow, KeyPathComparator<DeviceRow>>
    private var columns: some TableColumnContent<DeviceRow, KeyPathComparator<DeviceRow>> {
        TableColumn("Name", value: \.name) { row in
            if let device = row.device {
                NameCell(device: device)
            } else if case let .otherAccessories(count) = row.kind {
                OtherAccessoriesHeader.Name(count: count)
            }
        }
        .width(min: Columns.nameMin, ideal: Columns.nameIdeal)
        TableColumn("Room", value: \.room) { row in
            cellText(row.room)
        }
        .width(min: Columns.roomMin, ideal: Columns.roomIdeal)
        if !devices.isNarrow {
            // Below `devicesNarrowWidth` Type leaves; the glyph before the name stays, and Type stays filterable
            // through Filter (D-82, D-104).
            TableColumn("Type", value: \.typeName) { row in
                if let device = row.device {
                    // An other accessory's type says nothing ("Unknown"), so it reads "—" (mockup 05).
                    cellText(DeviceTableListing.isOtherAccessory(device) ? DeviceValueFormatter.placeholder
                        : row.typeName)
                }
            }
            .width(min: Columns.typeMin, ideal: Columns.typeIdeal)
        }
        TableColumn("Controls", value: \.controlsKey) { row in
            if let device = row.device {
                ReadingCellView(
                    cell: DeviceReadings.controls(of: device, lead: devices.leadCapability),
                    dimmed: !device.reachable,
                    onSelect: { devices.open(device.id, focusing: $0) }
                )
            }
        }
        .width(min: Columns.controlsMin, ideal: Columns.controlsIdeal)
        TableColumn("Readings", value: \.readingsKey) { row in
            if let device = row.device {
                ReadingCellView(
                    cell: DeviceReadings.readings(of: device, lead: devices.leadCapability),
                    dimmed: !device.reachable,
                    onSelect: { devices.open(device.id, focusing: $0) }
                )
            } else {
                OtherAccessoriesHeader.Hint()
            }
        }
        .width(min: Columns.readingsMin, ideal: Columns.readingsIdeal)
        TableColumn("Last seen", value: \.seenKey) { row in
            if let device = row.device {
                LastSeenCell(device: device, now: devices.now, short: devices.isNarrow)
            }
        }
        .width(min: Columns.lastSeenMin, ideal: Columns.lastSeenIdeal)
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

#Preview("Devices table") {
    DevicesTable(devices: DevicesPreview.model())
        .frame(
            width: DesignTokens.Metrics.minimumWindow.width * 1.3,
            height: DesignTokens.Metrics.minimumWindow.height
        )
}
