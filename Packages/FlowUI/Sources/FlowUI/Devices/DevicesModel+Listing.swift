// DevicesModel+Listing — what the Devices table and header show, derived from the model's devices, search and
// filters through `DeviceTableListing`: the visible devices and the "Other accessories" group (D-84), the
// unreachable count (D-82), the capability the Filter chips lead with (D-104) and the narrow layout (D-82).

import DeviceKit
import FlowEngine
import FlowStore
import Foundation

public extension DevicesModel {
    /// The selected home's devices (D-158); every device with one home or none.
    var homeDevices: [Device] {
        guard let homeScope else { return devices }
        return devices.filter { HomeScope.contains($0.home?.id, scope: homeScope) }
    }

    /// Closes the open page when its device is not in ``homeScope`` (the picker moved to another home, D-158).
    internal func closePageOutsideHome() {
        guard let opened = openedDevice, !HomeScope.contains(opened.home?.id, scope: homeScope) else { return }
        closePage()
    }

    /// Every device the search and filters keep, sorted.
    var visibleDevices: [Device] {
        DeviceTableListing.visible(homeDevices, query: DeviceQuery(
            search: searchText, unreachableOnly: showsOnlyUnreachable, filters: tableFilters, now: now,
            sortColumn: sortColumn, ascending: sortAscending
        ))
    }

    /// The visible devices outside the "Other accessories" group, and the group's (D-84).
    var visibleGroups: (main: [Device], other: [Device]) {
        DeviceTableListing.split(visibleDevices)
    }

    /// How many devices are unreachable; the header shows its chip only above zero (D-82).
    var unreachableCount: Int {
        DeviceTableListing.unreachableCount(in: homeDevices)
    }

    /// Whether the unreachable chip narrows the list: on, and something to show.
    var showsOnlyUnreachable: Bool {
        unreachableOnly && unreachableCount > 0
    }

    /// Whether a search or a filter narrows the list (the count reads "M of N").
    var isNarrowed: Bool {
        SectionCount.isSearching(searchText) || showsOnlyUnreachable || !tableFilters.isEmpty
    }

    /// The table's narrow layout (D-82).
    var isNarrow: Bool {
        DeviceTableListing.isNarrow(tableWidth: tableWidth)
    }

    /// The capability that leads the Controls and Readings cells: the one a Capability filter or a header menu's
    /// "is any of" on Controls / Readings names (D-104, D-106; `DeviceTableListing.lead(for:in:)`).
    var leadCapability: Capability? {
        DeviceTableListing.lead(for: tableFilters, in: homeDevices)
    }

    /// A header menu's (or the Filter editor's) value list (D-106): over the devices the search and the unreachable
    /// chip leave, under the query's other filters.
    internal func headerValues(_ query: TableValueQuery) async -> TableValueList {
        await DeviceTableListing.values(
            homeDevices, search: searchText, unreachableOnly: showsOnlyUnreachable, query: query, now: now
        )
    }

    /// A header menu's Apply: `filters` replace every filter on `column` (the chips show the result).
    internal func replaceFilters(on column: String, with filters: [RowFilter]) {
        tableFilters = SectionTableHeaderMenu.replacing(tableFilters, on: column, with: filters)
    }

    /// A header menu's sort row: that column, that direction (the same sort a header click sets).
    internal func sort(by column: DeviceSortColumn, ascending: Bool) {
        sortColumn = column
        sortAscending = ascending
    }

    /// Search and filters include the "Other accessories" group and open it on a match (D-84).
    internal func revealOtherAccessoriesOnMatch() {
        if isNarrowed, !otherAccessoriesExpanded, !visibleGroups.other.isEmpty {
            // Not remembered: the user's own open or close is what persists.
            isRevealingOtherAccessories = true
            otherAccessoriesExpanded = true
            isRevealingOtherAccessories = false
        }
    }
}
