// DataModel+Open — opening the Data section from another section with filters already set (D-85 "View history in
// Data"): the request `AppModel` carries across the section switch, the filter presets and the product words their
// chips read. The filters are ordinary `RowFilter`s, so the values are bound inside FlowStore like any other. Also
// Data as a Back / Forward place (D-101): `place`, `restore(_:)`, `hasTable(_:)`.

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

    /// A filter as it stands in a table, with the caption it still has (a Back / Forward entry, D-101).
    init(_ filter: RowFilter, caption: DataFilterCaption?) {
        self.filter = filter
        self.caption = caption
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

    /// The synchronous half of ``open(_:)``: the table and its filters are set when it returns, the rows follow
    /// `reloadPage()` (the Data section takes a request this way so no turn shows the previous table, D-101).
    func begin(_ request: DataOpenRequest) {
        isQueryMode = false
        resetState(to: request.table, filters: request.filters)
    }

    /// Where Data stands, as a Back / Forward place (D-101): the overview, or the open table with its filters (each
    /// with the chip words it still has), query mode and, in query mode, the editor's text.
    var place: NavigationPlace {
        guard let openTable else { return .dataOverview }
        let filters = grid.filters.map { DataFilterPreset($0, caption: caption(for: $0)) }
        return .dataTable(DataPlace(
            table: openTable, filters: filters, isQueryMode: isQueryMode, queryText: isQueryMode ? queryText : nil
        ))
    }

    /// Reopens `place` as Back / Forward found it, synchronously; `true` when the rows must be reloaded. A table
    /// already open with the same filters, mode and query text is left as it is (its sort, page and result survive).
    /// A table left in query mode comes back in query mode with the text it had and no result (the user runs it
    /// again; SQL never runs on Back), and its page is read too, so leaving query mode shows its rows.
    func restore(_ place: NavigationPlace) -> Bool {
        switch place {
        case .dataOverview:
            guard openTable != nil else { return false }
            // The table view and its focused field (search, SQL editor) go away without reporting the focus loss.
            isEditingText = false
            resetState(to: nil, filters: [])
            return false
        case let .dataTable(target):
            if self.place == place {
                return false
            }
            if openTable == nil {
                // The overview and its search field go away.
                isEditingText = false
            }
            resetState(to: target.table, filters: target.filters)
            isQueryMode = target.isQueryMode
            if let text = target.queryText {
                queryText = text
            }
            return true
        default:
            return false
        }
    }

    /// Whether `table` can still be opened: a built-in, or a user table the overview lists. Before the overview has
    /// loaded nothing is known to be gone.
    func hasTable(_ table: String) -> Bool {
        !isAvailable || BuiltInTable.isBuiltIn(table) || summaries.contains { $0.name == table }
    }
}
