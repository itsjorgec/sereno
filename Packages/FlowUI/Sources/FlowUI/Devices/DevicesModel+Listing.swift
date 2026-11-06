// DevicesModel+Listing — what the Devices table and header show, derived from the model's devices, search and
// filters through `DeviceTableListing`: the visible devices and the "Other accessories" group (D-84), the
// unreachable count (D-82), the Capability filter's choices (D-86) and the narrow layout (D-82).

import DeviceKit
import Foundation

public extension DevicesModel {
    /// Every device the search and filters keep, sorted.
    var visibleDevices: [Device] {
        DeviceTableListing.visible(devices, query: DeviceQuery(
            search: searchText, room: roomFilter, type: typeFilter, unreachableOnly: showsOnlyUnreachable,
            capability: capabilityFilter, filters: tableFilters, now: now, sortColumn: sortColumn,
            ascending: sortAscending
        ))
    }

    /// The visible devices outside the "Other accessories" group, and the group's (D-84).
    var visibleGroups: (main: [Device], other: [Device]) {
        DeviceTableListing.split(visibleDevices)
    }

    /// How many devices are unreachable; the header shows its chip only above zero (D-82).
    var unreachableCount: Int {
        DeviceTableListing.unreachableCount(in: devices)
    }

    /// Whether the unreachable chip narrows the list: on, and something to show.
    var showsOnlyUnreachable: Bool {
        unreachableOnly && unreachableCount > 0
    }

    /// Whether a search or a filter narrows the list (the count reads "M of N").
    var isNarrowed: Bool {
        SectionCount.isSearching(searchText) || roomFilter != nil || typeFilter != nil || capabilityFilter != nil
            || showsOnlyUnreachable || !tableFilters.isEmpty
    }

    /// The table's narrow layout (D-82).
    var isNarrow: Bool {
        DeviceTableListing.isNarrow(tableWidth: tableWidth)
    }

    var rooms: [String] {
        DeviceTableListing.rooms(in: devices)
    }

    var types: [DeviceType] {
        DeviceTableListing.types(in: devices)
    }

    /// The Capability filter's choices (D-86).
    var capabilityChoices: [DeviceCapabilityFilter] {
        DeviceTableListing.capabilities(in: devices)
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
