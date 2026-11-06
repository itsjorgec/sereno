// DeviceTableListing — the pure side of the Devices table (DESIGN §10, §11.9): search, Room/Type filters, the
// Filter chips (D-103) and column sorting. UIKit-free and tested on macOS.

import DeviceKit
import FlowStore
import Foundation

/// The sortable table columns (D-80).
public enum DeviceSortColumn: String, CaseIterable, Sendable, Hashable {
    case name
    case room
    case type
    case controls
    case readings
    case lastSeen
}

/// What the toolbar and the column headers ask for.
public struct DeviceQuery: Sendable, Hashable {
    public var search = ""
    public var room: String?
    public var type: DeviceType?
    /// The "N unreachable" chip (D-82): only the unreachable devices.
    public var unreachableOnly = false
    /// The Capability filter (D-86): devices with that capability, which leads its cell and sorts its column.
    public var capability: DeviceCapabilityFilter?
    /// The Filter chips (D-103), ANDed with everything above; `now` is what "last 24 h" counts back from.
    public var filters: [RowFilter]
    public var now: Date
    public var sortColumn: DeviceSortColumn = .name
    public var ascending = true

    public init(
        search: String = "", room: String? = nil, type: DeviceType? = nil, unreachableOnly: Bool = false,
        capability: DeviceCapabilityFilter? = nil, filters: [RowFilter] = [], now: Date = .distantPast,
        sortColumn: DeviceSortColumn = .name, ascending: Bool = true
    ) {
        self.search = search
        self.room = room
        self.type = type
        self.unreachableOnly = unreachableOnly
        self.capability = capability
        self.filters = filters
        self.now = now
        self.sortColumn = sortColumn
        self.ascending = ascending
    }
}

public enum DeviceTableListing {
    /// The room filter's "Unassigned" bucket (devices with no room).
    public static let noRoom = "Unassigned"

    /// Devices matching `search` (case-insensitive over name, room, type and capability names), the optional
    /// room, type and capability filters, with `unreachableOnly` only the unreachable ones (D-82, D-86), and every
    /// Filter chip in `filters` (D-103, matched at `now`).
    public static func filter(
        _ devices: [Device],
        search: String = "",
        room: String? = nil,
        type: DeviceType? = nil,
        unreachableOnly: Bool = false,
        capability: DeviceCapabilityFilter? = nil,
        filters: [RowFilter] = [],
        now: Date = .distantPast
    ) -> [Device] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return devices.filter { device in
            if !filters.isEmpty, !TableFilterMatcher.matchesAll(filters, columns: filterColumns, now: now, value: {
                filterValue(of: device, column: $0)
            }) {
                return false
            }
            if unreachableOnly, device.reachable {
                return false
            }
            if let capability, !has(device, capability) {
                return false
            }
            if let room, roomName(of: device) != room {
                return false
            }
            if let type, device.type != type {
                return false
            }
            guard !query.isEmpty else { return true }
            let haystack = [device.name, roomName(of: device), DeviceLabels.typeName(device.type)]
                + device.capabilities.flatMap { [$0.stringValue, DeviceLabels.name(of: $0, on: device)] }
            return haystack.contains { $0.lowercased().contains(query) }
        }
    }

    /// `devices` ordered by `column`; ties fall back to name then id so the order is stable. With a Capability
    /// filter, the column holding it sorts by its value (D-86).
    public static func sort(
        _ devices: [Device],
        by column: DeviceSortColumn,
        ascending: Bool = true,
        capability: DeviceCapabilityFilter? = nil
    ) -> [Device] {
        devices.sorted { lhs, rhs in
            let result = compare(lhs, rhs, by: column, capability: capability)
            if result != .orderedSame {
                return ascending ? result == .orderedAscending : result == .orderedDescending
            }
            // The tie-breakers stay ascending in both directions.
            let name = lhs.name.localizedStandardCompare(rhs.name)
            if name != .orderedSame {
                return name == .orderedAscending
            }
            return lhs.id.rawValue < rhs.id.rawValue
        }
    }

    /// Search, filter, then sort.
    public static func visible(_ devices: [Device], query: DeviceQuery) -> [Device] {
        sort(
            filter(
                devices, search: query.search, room: query.room, type: query.type,
                unreachableOnly: query.unreachableOnly, capability: query.capability, filters: query.filters,
                now: query.now
            ),
            by: query.sortColumn, ascending: query.ascending, capability: query.capability
        )
    }

    // MARK: Filter chips (D-103)

    /// The Filter editor's columns: every column the table shows, in its order, plus Capability (any of the device's
    /// capability names, as the table writes them) and Reachable. Controls and Readings filter as the readings'
    /// text ("Brightness 75%"), any one of them.
    static let filterColumns: [TableFilterColumn] = [
        TableFilterColumn(id: "name", title: "Name", type: .text),
        TableFilterColumn(id: "room", title: "Room", type: .text),
        TableFilterColumn(id: "type", title: "Type", type: .text),
        TableFilterColumn(id: "capability", title: "Capability", type: .text),
        TableFilterColumn(id: "controls", title: "Controls", type: .text),
        TableFilterColumn(id: "readings", title: "Readings", type: .text),
        TableFilterColumn(id: "reachable", title: "Reachable", type: .boolean),
        TableFilterColumn(id: "lastSeen", title: "Last seen", type: .datetime),
    ]

    /// `device`'s value for a filter column, as the table shows it.
    static func filterValue(of device: Device, column: String) -> TableFilterValue {
        switch column {
        case "name": .text(device.name)
        case "room": .text(roomName(of: device))
        case "type": .text(DeviceLabels.typeName(device.type))
        case "capability": .texts(device.capabilities.map { DeviceLabels.name(of: $0, on: device) })
        case "controls": .texts(DeviceReadings.controls(of: device).readings.map(\.label))
        case "readings": .texts(readingTexts(of: device))
        case "reachable": .boolean(device.reachable)
        case "lastSeen": .date(device.lastSeen)
        default: .none
        }
    }

    /// The Readings cell's text: each reading ("Humidity 48%"), then the unnamed characteristics' lines.
    private static func readingTexts(of device: Device) -> [String] {
        let cell = DeviceReadings.readings(of: device)
        return cell.readings.map(\.label) + cell.unnamedOthers
    }

    /// Whether `device` belongs in the closing "Other accessories" group (D-84): type unknown and nothing with a
    /// standard capability.
    public static func isOtherAccessory(_ device: Device) -> Bool {
        device.type == .unknown && DeviceReadings.hasNoStandardCapability(device)
    }

    /// `devices` (already filtered and sorted) split into the table's body and the "Other accessories" group,
    /// each keeping its order (D-84).
    public static func split(_ devices: [Device]) -> (main: [Device], other: [Device]) {
        (devices.filter { !isOtherAccessory($0) }, devices.filter(isOtherAccessory))
    }

    /// How many devices are unreachable: the header's "N unreachable" chip, shown only above zero (D-82).
    public static func unreachableCount(in devices: [Device]) -> Int {
        devices.count { !$0.reachable }
    }

    /// Whether the table takes its narrow layout (D-82): below `Metrics.devicesNarrowWidth` the Type column
    /// leaves and the unreachable chip shortens. A width of zero (not measured yet) is wide.
    public static func isNarrow(tableWidth: CGFloat) -> Bool {
        tableWidth > 0 && tableWidth < DesignTokens.Metrics.devicesNarrowWidth
    }

    /// Distinct rooms, sorted, with "Unassigned" last when a device has none.
    public static func rooms(in devices: [Device]) -> [String] {
        let named = Set(devices.compactMap { $0.room?.isEmpty == false ? $0.room : nil })
        let sorted = named.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return devices.contains { roomName(of: $0) == noRoom } ? sorted + [noRoom] : sorted
    }

    /// Distinct types, sorted by display name.
    public static func types(in devices: [Device]) -> [DeviceType] {
        Set(devices.map(\.type)).sorted {
            DeviceLabels.typeName($0).localizedStandardCompare(DeviceLabels.typeName($1)) == .orderedAscending
        }
    }

    /// The Capability filter's choices (D-86): the standard capabilities present in the Home in
    /// `Capability.standard` order, then "Other characteristics" when any device has one.
    public static func capabilities(in devices: [Device]) -> [DeviceCapabilityFilter] {
        let present = Set(devices.flatMap(\.capabilities))
        let standard = Capability.standard.filter(present.contains).map(DeviceCapabilityFilter.capability)
        return standard + (present.contains(where: \.isVendor) ? [.other] : [])
    }

    /// The popup's title for a choice: the capability's name, or "Other characteristics" (D-83, D-86).
    public static func title(of filter: DeviceCapabilityFilter) -> String {
        switch filter {
        case let .capability(capability): DeviceLabels.name(of: capability)
        case .other: "Other characteristics"
        }
    }

    static func has(_ device: Device, _ filter: DeviceCapabilityFilter) -> Bool {
        switch filter {
        case let .capability(capability): device.capabilities.contains(capability)
        case .other: device.capabilities.contains(where: \.isVendor)
        }
    }

    static func roomName(of device: Device) -> String {
        guard let room = device.room, !room.isEmpty else { return noRoom }
        return room
    }

    private static func compare(
        _ lhs: Device, _ rhs: Device, by column: DeviceSortColumn, capability: DeviceCapabilityFilter?
    ) -> ComparisonResult {
        switch column {
        case .name:
            lhs.name.localizedStandardCompare(rhs.name)
        case .room:
            roomName(of: lhs).localizedStandardCompare(roomName(of: rhs))
        case .type:
            DeviceLabels.typeName(lhs.type).localizedStandardCompare(DeviceLabels.typeName(rhs.type))
        case .controls, .readings:
            DeviceReadingSort.compare(lhs, rhs, column: column, filter: capability)
        case .lastSeen:
            compare(lhs.lastSeen?.timeIntervalSince1970 ?? 0, rhs.lastSeen?.timeIntervalSince1970 ?? 0)
        }
    }

    private static func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
    }
}
