import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

struct DeviceTableListingTests {
    private let all = DeviceFixtures.all

    @Test func searchMatchesNameRoomTypeAndCapability() {
        #expect(DeviceTableListing.filter(all, search: "lamp").map(\.name) == ["Living Room Lamp"])
        #expect(DeviceTableListing.filter(all, search: "hallway").map(\.name) == ["Hall Motion"])
        #expect(DeviceTableListing.filter(all, search: "LOCK").map(\.name) == ["Front Door"])
        #expect(DeviceTableListing.filter(all, search: "humidity").map(\.name) == ["Bedroom Climate"])
        #expect(DeviceTableListing.filter(all, search: "  ").count == 4)
        #expect(DeviceTableListing.filter(all, search: "zzz").isEmpty)
    }

    @Test func searchMatchesHomeKitCharacteristicNames() {
        var climate = DeviceFixtures.climate
        climate.capabilityNames = ["custom(vendor.x)": "Air Pressure"]
        #expect(DeviceTableListing.filter([DeviceFixtures.lamp, climate], search: "pressure").map(\.name)
            == ["Bedroom Climate"])
        #expect(DeviceLabels.name(of: .custom("vendor.x"), on: climate) == "Air Pressure")
        #expect(DeviceLabels
            .name(of: .custom("vendor.x"), on: DeviceFixtures.climate) == "Vendor characteristic · VENDOR.X")
        #expect(DeviceLabels.name(of: .humidity, on: climate) == "Humidity")
        let draft = DeviceFlowDraft(device: climate, capability: .custom("vendor.x"))
        #expect(draft.action().name == "Bedroom Climate · Air Pressure")
    }

    @Test func roomAndTypeFiltersCombine() {
        #expect(DeviceTableListing.filter(all, room: "Bedroom").count == 1)
        #expect(DeviceTableListing.filter(all, room: DeviceTableListing.noRoom).map(\.name) == ["Front Door"])
        #expect(DeviceTableListing.filter(all, type: .sensor).count == 2)
        #expect(DeviceTableListing.filter(all, room: "Bedroom", type: .light).isEmpty)
    }

    @Test func roomsAndTypesAreDistinctAndSorted() {
        #expect(DeviceTableListing.rooms(in: all) == ["Bedroom", "Hallway", "Living Room", "Unassigned"])
        #expect(DeviceTableListing.types(in: all) == [.light, .lock, .sensor])
    }

    @Test(arguments: [
        (DeviceSortColumn.name, ["Bedroom Climate", "Front Door", "Hall Motion", "Living Room Lamp"]),
        (.room, ["Bedroom Climate", "Hall Motion", "Living Room Lamp", "Front Door"]),
        (.type, ["Living Room Lamp", "Front Door", "Bedroom Climate", "Hall Motion"]),
        (.capabilities, ["Front Door", "Hall Motion", "Bedroom Climate", "Living Room Lamp"]),
        (.reachable, ["Bedroom Climate", "Front Door", "Hall Motion", "Living Room Lamp"]),
        (.lastSeen, ["Front Door", "Bedroom Climate", "Living Room Lamp", "Hall Motion"]),
    ])
    func sortsAscending(column: DeviceSortColumn, expected: [String]) {
        #expect(DeviceTableListing.sort(all, by: column).map(\.name) == expected)
    }

    @Test func descendingReversesThePrimaryKeyOnly() {
        let sorted = DeviceTableListing.sort(all, by: .type, ascending: false).map(\.name)
        #expect(sorted == ["Bedroom Climate", "Hall Motion", "Front Door", "Living Room Lamp"])
    }

    @Test func lastValueSortsByTheFormattedSummary() {
        let sorted = DeviceTableListing.sort(all, by: .lastValue).map(\.name)
        // "21.3 °C" < "Clear" < "On · 60%" < "Secured"
        #expect(sorted == ["Bedroom Climate", "Hall Motion", "Living Room Lamp", "Front Door"])
    }

    @Test func visibleSearchesThenSorts() {
        let result = DeviceTableListing.visible(
            all, query: DeviceQuery(search: "o", sortColumn: .name, ascending: false)
        )
        #expect(result.map(\.name) == ["Living Room Lamp", "Hall Motion", "Front Door", "Bedroom Climate"])
    }
}
