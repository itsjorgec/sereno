// DevicesTable — the Devices table (DESIGN §10, mockup 05 option A, D-80), drawn by `SectionGrid` (D-106) in the
// system table's look (D-102): Name (type glyph, then name) · Room · Type · Controls · Readings · Last seen, sortable
// on
// every column, live. An unreachable row says so in Last seen (D-82); below 1 100 pt the Type column leaves. One click
// on a row (or ↩) opens the device's page in place of the table; a click on one reading opens it on that capability
// (D-81, D-85). Accessories of type unknown with nothing standard close the table under "Other accessories" (D-84).
// The table never writes to a device (D-81).
//
// Live cells: a row is one `Device` value, so one device reporting redraws its row only; the lead capability and the
// narrow layout are the grid's `context`; Last seen reads the model's clock in its own cell (`LiveLastSeenCell`).

import DeviceKit
import SwiftUI

struct DevicesTable: View {
    @Bindable var devices: DevicesModel
    /// The header hover state; tests pass their own to drive it (`DevicesTableHostedTests`).
    var hover: SectionGridHeaderHover?

    /// The table's selection. While a page is open the hidden table never moves the selection (the page's device is
    /// the selected row).
    private var selection: Binding<DeviceID?> {
        Binding(
            get: { devices.selectedID },
            set: { id in
                guard devices.openedID == nil else { return }
                devices.selectedID = id
            }
        )
    }

    /// The header's chevron follows the model, so a sort set outside the header shows.
    private var sort: Binding<SectionGridSort> {
        Binding(
            get: { SectionGridSort(column: devices.sortColumn.rawValue, ascending: devices.sortAscending) },
            set: { grid in
                guard let column = Self.header(grid.column)?.sort else { return }
                devices.sortColumn = column
                devices.sortAscending = grid.ascending
            }
        )
    }

    var body: some View {
        let rows = DeviceTableRow.rows(devices.visibleGroups)
        let context = DeviceTableContext(lead: devices.leadCapability, isNarrow: devices.isNarrow)
        let isEmpty = rows.main.isEmpty && rows.other.isEmpty
        SectionGrid(
            "Devices",
            rows: rows.main,
            columns: columns(context),
            sort: sort,
            selection: selection,
            // D-85: a drill-down list; one click on a row opens its page, ↩ opens the selected row.
            activation: .singleClick,
            onOpen: { id in
                // The hidden table (a page is open) may still hold the keyboard: it opens nothing then.
                guard devices.openedID == nil else { return }
                devices.open(id)
            },
            group: rows.other.isEmpty ? nil : SectionGridGroup(
                title: OtherAccessoriesHeader.title, count: rows.other.count,
                isExpanded: $devices.otherAccessoriesExpanded, rows: rows.other
            ) { column in
                switch Self.header(column)?.sort {
                case .name: OtherAccessoriesHeader.Name(count: rows.other.count)
                case .readings: OtherAccessoriesHeader.Hint()
                default: EmptyView()
                }
            },
            context: context,
            columnWidths: $devices.columnWidths,
            headerAccessory: headerMenu,
            onWidthChange: { devices.tableWidth = $0 },
            emptyState: isEmpty ? AnyView(emptyState) : nil,
            // D-141: "Filter for …" / "Exclude …" on a right-clicked cell, through the Filter chips (D-103).
            quickFilter: SectionGridQuickFilter(
                columns: DeviceTableListing.filterColumns,
                value: { DeviceTableListing.filterValue(of: $0.device, column: $1) },
                filters: $devices.tableFilters
            ),
            hover: hover
        )
    }

    // MARK: Header menus (D-106)

    /// Every header's menu: sort by the column, filter by its value checklist or a condition. Capability and Reachable
    /// have no header and filter through Filter only. The button reads the model in the header cell's own body, so a
    /// filter or sort change redraws the header cells, never a row.
    private var headerMenu: (String, Bool) -> AnyView {
        let devices = devices
        return { id, hovered in
            guard let header = Self.header(id) else { return AnyView(EmptyView()) }
            return AnyView(TableHeaderMenuButton(
                column: header.filter, isHeaderHovered: hovered,
                sort: SectionTableHeaderMenu.sort(
                    column: header.id, sortedColumn: devices.sortColumn.rawValue, ascending: devices.sortAscending
                ),
                filters: devices.tableFilters,
                values: { [devices] in await devices.headerValues($0) },
                onSort: { [devices] in devices.sort(by: header.sort, ascending: $0) },
                onApply: { [devices] in devices.replaceFilters(on: header.id, with: $0) }
            ))
        }
    }

    // MARK: Columns

    /// One header of the table: its column id (the grid's, the sort's raw value and the `TableFilterColumn.id`, one
    /// string), the sort column a click sets and the filter column D-106's header menu edits.
    struct Header: Equatable {
        let sort: DeviceSortColumn
        let filter: TableFilterColumn

        var id: String {
            sort.rawValue
        }

        var title: String {
            filter.title
        }
    }

    /// The headers in the table's order: the one mapping of column id ↔ sort column ↔ filter column (D-103, D-106).
    static let headers: [Header] = [.name, .room, .type, .controls, .readings, .lastSeen].compactMap { sort in
        DeviceTableListing.filterColumns.first { $0.id == sort.rawValue }.map { Header(sort: sort, filter: $0) }
    }

    /// The header of column `id`, `nil` for an id the table does not have.
    static func header(_ id: String) -> Header? {
        headers.first { $0.id == id }
    }

    private typealias Columns = DesignTokens.Metrics.DeviceColumns

    /// Min / ideal widths per sort column (`Metrics.DeviceColumns`).
    private static func width(_ column: DeviceSortColumn) -> (min: CGFloat, ideal: CGFloat) {
        switch column {
        case .name: (Columns.nameMin, Columns.nameIdeal)
        case .room: (Columns.roomMin, Columns.roomIdeal)
        case .type: (Columns.typeMin, Columns.typeIdeal)
        case .controls: (Columns.controlsMin, Columns.controlsIdeal)
        case .readings: (Columns.readingsMin, Columns.readingsIdeal)
        case .lastSeen: (Columns.lastSeenMin, Columns.lastSeenIdeal)
        }
    }

    private func columns(_ context: DeviceTableContext) -> [SectionGridColumn<DeviceTableRow>] {
        let devices = devices
        return Self.headers.map { header in
            SectionGridColumn(header.title, id: header.id, width: Self.width(header.sort)) { row in
                Self.cell(header.sort, row: row, context: context, devices: devices)
            }
            // Below `devicesNarrowWidth` Type leaves; the glyph before the name stays (and speaks the type), and Type
            // stays filterable through Filter (D-82, D-104).
            .hidden(header.sort == .type && context.isNarrow)
        }
    }

    @ViewBuilder
    private static func cell(
        _ column: DeviceSortColumn, row: DeviceTableRow, context: DeviceTableContext, devices: DevicesModel
    ) -> some View {
        let device = row.device
        switch column {
        case .name:
            NameCell(device: device, speaksType: context.isNarrow)
        case .room:
            SectionGridText(DeviceTableListing.roomName(of: device))
        case .type:
            // An other accessory's type says nothing ("Unknown"), so it reads "—" (mockup 05).
            SectionGridText(DeviceTableListing.isOtherAccessory(device) ? DeviceValueFormatter.placeholder
                : DeviceLabels.typeName(device.type))
        case .controls:
            ReadingCellView(
                cell: DeviceReadings.controls(of: device, lead: context.lead), dimmed: !device.reachable,
                onSelect: { devices.open(device.id, focusing: $0) }
            )
        case .readings:
            ReadingCellView(
                cell: DeviceReadings.readings(of: device, lead: context.lead), dimmed: !device.reachable,
                onSelect: { devices.open(device.id, focusing: $0) }
            )
        case .lastSeen:
            LiveLastSeenCell(device: device, devices: devices, short: context.isNarrow)
        }
    }

    // MARK: Empty state

    @ViewBuilder
    private var emptyState: some View {
        switch devices.loadState {
        case .idle, .waitingForRuntime:
            SectionPlaceholder(symbol: "hourglass", title: "Starting…", message: "Waiting for HomeKit.")
        case .loaded, .failed:
            if devices.homeDevices.isEmpty {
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
}

#Preview("Devices table") {
    DevicesTable(devices: DevicesPreview.model())
        .frame(
            width: DesignTokens.Metrics.minimumWindow.width * 1.3,
            height: DesignTokens.Metrics.minimumWindow.height
        )
}
