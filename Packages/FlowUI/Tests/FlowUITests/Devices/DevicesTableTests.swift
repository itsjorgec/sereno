import DeviceKit
import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

/// The Devices table on `SectionGrid` (D-106), its pure side: the one mapping of column id ↔ sort ↔ filter column,
/// the row value (one device changing changes one row; the clock alone changes none), and the display order that
/// previous / next follows (D-85).
@MainActor
struct DevicesTableTests {
    /// A settable clock for the model.
    @MainActor
    final class Clock {
        var now = Date(timeIntervalSince1970: 10000)
    }

    /// A model over `devices` without a hub: the devices arrive as events, as the hub's would.
    static func model(_ devices: [Device], clock: Clock = Clock()) -> DevicesModel {
        let model = DevicesModel(
            hubProvider: { nil },
            defaults: UserDefaults(suiteName: "devices-table-\(UUID().uuidString)") ?? UserDefaults(),
            clock: { clock.now }
        )
        for device in devices {
            model.handle(.deviceAdded(device))
        }
        return model
    }

    // MARK: Column mapping

    @Test func everyHeaderMapsOneIdToItsSortAndFilterColumn() {
        #expect(DevicesTable.headers.map(\.sort) == DeviceSortColumn.allCases)
        #expect(DevicesTable.headers.map(\.title) == ["Name", "Room", "Type", "Controls", "Readings", "Last seen"])
        for header in DevicesTable.headers {
            #expect(header.id == header.sort.rawValue)
            #expect(header.filter.id == header.id, "the header menu edits the filter the Filter button does")
            #expect(DeviceTableListing.filterColumns.contains(header.filter))
            #expect(DevicesTable.header(header.id) == header)
        }
    }

    @Test func filterOnlyColumnsHaveNoHeader() {
        #expect(DevicesTable.header("capability") == nil)
        #expect(DevicesTable.header("reachable") == nil)
        #expect(DevicesTable.header("") == nil)
    }

    @Test func aHeaderClickSortsByItsColumnAndReversesOnTheSecond() throws {
        var sort = SectionGridSort(column: DeviceSortColumn.name.rawValue)
        sort = sort.toggled(by: DeviceSortColumn.lastSeen.rawValue)
        #expect(try #require(DevicesTable.header(sort.column)).sort == .lastSeen && sort.ascending)
        sort = sort.toggled(by: DeviceSortColumn.lastSeen.rawValue)
        #expect(!sort.ascending)
    }

    // MARK: Row value

    @Test func oneDeviceReportingChangesOneRow() {
        let model = Self.model(DeviceFixtures.all + [DeviceFixtures.hub])
        let before = DeviceTableRow.rows(model.visibleGroups)
        model.handle(.stateChanged(
            device: DeviceFixtures.lamp.id, capability: .brightness, value: 12, previous: 60,
            at: Date(timeIntervalSince1970: 3000)
        ))
        let after = DeviceTableRow.rows(model.visibleGroups)
        #expect(before.main.map(\.id) == after.main.map(\.id))
        let changed = zip(before.main, after.main).filter { $0 != $1 }.map(\.1.id)
        #expect(changed == [DeviceFixtures.lamp.id])
        #expect(before.other == after.other)
    }

    @Test func reachabilityChangesThatRowOnly() {
        let model = Self.model(DeviceFixtures.all)
        let before = DeviceTableRow.rows(model.visibleGroups).main
        model.handle(.reachabilityChanged(device: DeviceFixtures.motion.id, reachable: false, at: Date()))
        let after = DeviceTableRow.rows(model.visibleGroups).main
        #expect(zip(before, after).filter { $0 != $1 }.map(\.1.id) == [DeviceFixtures.motion.id])
    }

    @Test func theClockAloneChangesNoRowAndNoContext() {
        let clock = Clock()
        let model = Self.model(DeviceFixtures.all + [DeviceFixtures.hub], clock: clock)
        let rows = DeviceTableRow.rows(model.visibleGroups)
        let context = DeviceTableContext(lead: model.leadCapability, isNarrow: model.isNarrow)
        clock.now += 60
        model.tick()
        #expect(model.now == clock.now)
        let ticked = DeviceTableRow.rows(model.visibleGroups)
        #expect(rows.main == ticked.main && rows.other == ticked.other)
        #expect(DeviceTableContext(lead: model.leadCapability, isNarrow: model.isNarrow) == context)
    }

    @Test func aCapabilityFilterChangesTheContextNotTheRows() {
        let model = Self.model(DeviceFixtures.all)
        let context = DeviceTableContext(lead: model.leadCapability, isNarrow: model.isNarrow)
        model.tableFilters = [RowFilter(column: "capability", op: .equals, value: "Brightness")]
        let led = DeviceTableContext(lead: model.leadCapability, isNarrow: model.isNarrow)
        #expect(led.lead == .brightness)
        #expect(led != context)
    }

    @Test func theNarrowWidthIsContext() {
        let model = Self.model(DeviceFixtures.all)
        model.tableWidth = DesignTokens.Metrics.devicesNarrowWidth + 1
        #expect(!model.isNarrow)
        model.tableWidth = DesignTokens.Metrics.devicesNarrowWidth - 1
        #expect(DeviceTableContext(lead: nil, isNarrow: model.isNarrow).isNarrow)
    }

    // MARK: Order

    @Test func theDisplayOrderIsThePageOrderWithTheGroupLast() {
        let model = Self.model(DeviceFixtures.all + [DeviceFixtures.hub])
        for (column, ascending) in [(DeviceSortColumn.name, true), (.name, false), (.lastSeen, true), (.room, false)] {
            model.sortColumn = column
            model.sortAscending = ascending
            let rows = DeviceTableRow.rows(model.visibleGroups)
            #expect(rows.other.map(\.id) == [DeviceFixtures.hub.id], "the group stays last whatever the sort")
            #expect((rows.main + rows.other).map(\.id) == model.pageOrder, "\(column) \(ascending)")
        }
    }

    @Test func columnWidthsStayInTheModel() {
        let model = Self.model(DeviceFixtures.all)
        model.columnWidths["room"] = 200
        #expect(model.columnWidths == ["room": 200])
    }
}
