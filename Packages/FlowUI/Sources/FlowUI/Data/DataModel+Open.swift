// DataModel+Open — opening the Data section from another section with filters already set (D-85 "View history in
// Data"): the request `AppModel` carries across the section switch, the filter presets and the product words their
// chips read. The filters are ordinary `RowFilter`s, so the values are bound inside FlowStore like any other.

import FlowStore
import Foundation

/// What a filter chip reads instead of its raw column and value: "device is Dining Lights", never the device id.
struct DataFilterCaption: Hashable, Sendable {
    /// The column word ("device", "capability").
    let column: String
    /// The value in product words ("Dining Lights", "Brightness").
    let value: String
    /// The filter as it was set; once edited, the chip reads the filter itself.
    let filter: RowFilter
}

/// A filter to set when a table opens, with the words its chip reads.
struct DataFilterPreset: Hashable, Sendable {
    let filter: RowFilter
    let caption: DataFilterCaption?

    init(_ filter: RowFilter, column: String? = nil, value: String? = nil) {
        self.filter = filter
        caption = value.map { DataFilterCaption(column: column ?? filter.column, value: $0, filter: filter) }
    }
}

/// "Open this table with these filters", handed from one section to Data through `AppModel.pendingDataOpen`. `id`
/// makes a second identical request a new one.
struct DataOpenRequest: Hashable, Sendable, Identifiable {
    let id = UUID()
    let table: String
    let filters: [DataFilterPreset]

    /// Device events of one device and capability, newest first. The device is matched by id (the hidden
    /// `device_id` column), so two devices with the same name are not mixed; the chip reads the device's name.
    static func deviceHistory(
        deviceID: String, deviceName: String, capability: String, capabilityName: String
    ) -> DataOpenRequest {
        DataOpenRequest(table: BuiltInTable.deviceEvents, filters: [
            DataFilterPreset(
                RowFilter(column: "device_id", op: .equals, value: deviceID), column: "device", value: deviceName
            ),
            DataFilterPreset(
                RowFilter(column: "capability", op: .equals, value: capability), value: capabilityName
            ),
        ])
    }
}

extension DataModel {
    /// Opens `table` with `filters` already set and the default order (the log newest first), leaving query mode:
    /// "View history in Data" from a device page. Each preset's caption is what its chip reads. Always resets, even
    /// when `table` is already open.
    func open(_ table: String, filters: [DataFilterPreset]) async {
        isQueryMode = false
        await reset(to: table, filters: filters)
    }

    /// The caption of `filter` while it is still the filter it was set as; an edited filter reads its own words.
    func caption(for filter: RowFilter) -> DataFilterCaption? {
        filterCaptions[filter.id].flatMap { $0.filter == filter ? $0 : nil }
    }

    func open(_ request: DataOpenRequest) async {
        await open(request.table, filters: request.filters)
    }
}
