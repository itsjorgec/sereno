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
        // Controls: the lamp's On / off, then nothing (lock's Lock ranks after On / off by capability order).
        (.controls, ["Living Room Lamp", "Front Door", "Bedroom Climate", "Hall Motion"]),
        // Readings: Temperature (index 4) before Motion (6); the lamp and the lock have none.
        (.readings, ["Bedroom Climate", "Hall Motion", "Front Door", "Living Room Lamp"]),
        (.lastSeen, ["Front Door", "Bedroom Climate", "Living Room Lamp", "Hall Motion"]),
    ])
    func sortsAscending(column: DeviceSortColumn, expected: [String]) {
        #expect(DeviceTableListing.sort(all, by: column).map(\.name) == expected)
    }

    @Test func descendingReversesThePrimaryKeyOnly() {
        let sorted = DeviceTableListing.sort(all, by: .type, ascending: false).map(\.name)
        #expect(sorted == ["Bedroom Climate", "Hall Motion", "Front Door", "Living Room Lamp"])
    }

    @Test func unreachableCountAndFilter() {
        #expect(DeviceTableListing.unreachableCount(in: all) == 1)
        #expect(DeviceTableListing.filter(all, unreachableOnly: true).map(\.name) == ["Bedroom Climate"])
        #expect(DeviceTableListing.filter(all, room: "Hallway", unreachableOnly: true).isEmpty)
        #expect(DeviceTableListing.visible(all, query: DeviceQuery(unreachableOnly: true)).count == 1)
    }

    @Test func narrowLayoutBelowElevenHundredPoints() {
        #expect(!DeviceTableListing.isNarrow(tableWidth: 0))
        #expect(DeviceTableListing.isNarrow(tableWidth: 1000))
        #expect(DeviceTableListing.isNarrow(tableWidth: 1099))
        #expect(!DeviceTableListing.isNarrow(tableWidth: 1100))
        #expect(!DeviceTableListing.isNarrow(tableWidth: 1400))
    }

    @Test func otherAccessoriesAreUnknownWithNothingStandard() {
        #expect(DeviceTableListing.isOtherAccessory(DeviceFixtures.hub))
        var typed = DeviceFixtures.hub
        typed.type = .sensor
        #expect(!DeviceTableListing.isOtherAccessory(typed))
        var standard = DeviceFixtures.hub
        standard.capabilities.append(.battery)
        #expect(!DeviceTableListing.isOtherAccessory(standard))
        #expect(!DeviceTableListing.isOtherAccessory(DeviceFixtures.climate))
    }

    @Test func splitKeepsOrderAndPutsTheGroupLast() {
        let sorted = DeviceTableListing.sort(all + [DeviceFixtures.hub], by: .name)
        #expect(sorted.first?.name == "Aqara Hub")
        let split = DeviceTableListing.split(sorted)
        #expect(split.main.map(\.name) == ["Bedroom Climate", "Front Door", "Hall Motion", "Living Room Lamp"])
        #expect(split.other.map(\.name) == ["Aqara Hub"])
    }

    @Test func capabilityChoicesAreStandardInOrderThenOther() {
        let choices = DeviceTableListing.capabilities(in: all)
        #expect(choices == [
            .capability(.onOff), .capability(.brightness), .capability(.colorTemperature),
            .capability(.temperature), .capability(.humidity), .capability(.motion), .capability(.lock),
            .capability(.battery), .other,
        ])
        #expect(DeviceTableListing.title(of: .other) == "Other characteristics")
        #expect(DeviceTableListing.title(of: .capability(.co2)) == "CO₂")
        #expect(DeviceTableListing.capabilities(in: [DeviceFixtures.lamp]).last == .capability(.colorTemperature))
    }

    @Test func capabilityFilterKeepsDevicesThatHaveIt() {
        #expect(DeviceTableListing.filter(all, capability: .capability(.battery)).map(\.name) == ["Hall Motion"])
        #expect(DeviceTableListing.filter(all, capability: .other).map(\.name) == ["Bedroom Climate"])
        #expect(DeviceTableListing.filter(all, capability: .capability(.co2)).isEmpty)
    }

    @Test func aFilteredCapabilitySortsItsColumnByValue() {
        func sensor(_ n: Int, _ name: String, battery: JSONValue?) -> Device {
            Device(
                id: DeviceFixtures.id(n), backend: "homekit", name: name, room: nil, type: .sensor,
                capabilities: [.temperature, .battery], reachable: true, lastSeen: nil,
                state: ["temperature": .number(Double(30 - n))].merging(
                    battery.map { ["battery": $0] } ?? [:]
                ) { $1 }
            )
        }
        let devices = [
            sensor(1, "A", battery: 90),
            sensor(2, "B", battery: 8),
            sensor(3, "C", battery: 28),
            sensor(4, "D", battery: nil),
        ]
        let query = DeviceQuery(capability: .capability(.battery), sortColumn: .readings)
        #expect(DeviceTableListing.visible(devices, query: query).map(\.name) == ["B", "C", "A", "D"])
        var descending = query
        descending.ascending = false
        #expect(DeviceTableListing.visible(devices, query: descending).map(\.name) == ["D", "A", "C", "B"])
        // Without the filter the column sorts by its leading reading, Temperature.
        #expect(DeviceTableListing.sort(devices, by: .readings).map(\.name) == ["D", "C", "B", "A"])
    }

    @Test func readingValuesCompareByKind() {
        typealias Value = DeviceReadingSort.Value
        #expect(DeviceReadingSort.compare(Value.number(2), .number(10)) == .orderedAscending)
        #expect(DeviceReadingSort.compare(Value.text("Room 2"), .text("Room 10")) == .orderedAscending)
        #expect(DeviceReadingSort.compare(Value.number(99), .text("a")) == .orderedAscending)
        #expect(DeviceReadingSort.compare(Value.text("a"), .missing) == .orderedAscending)
        #expect(DeviceReadingSort.compare(Value.missing, .number(1)) == .orderedDescending)
        #expect(DeviceReadingSort.compare(Value.missing, .missing) == .orderedSame)
        #expect(Value(.bool(true), text: "On") == .number(1))
        #expect(Value(.object(["h": 1]), text: "H 1") == .text("H 1"))
        #expect(Value(.null, text: "—") == .missing)
    }

    @Test func aFilterBelongsToTheColumnThatHoldsIt() {
        #expect(DeviceReadingSort.column(for: .capability(.brightness)) == .controls)
        #expect(DeviceReadingSort.column(for: .capability(.battery)) == .readings)
        #expect(DeviceReadingSort.column(for: .other) == .readings)
        // A filter in the other column leaves this one sorting by its lead.
        let key = DeviceReadingSort.key(DeviceFixtures.lamp, column: .controls, filter: .capability(.battery))
        #expect(key.rank == 0 && key.value == .number(1))
    }

    @Test func visibleSearchesThenSorts() {
        let result = DeviceTableListing.visible(
            all, query: DeviceQuery(search: "o", sortColumn: .name, ascending: false)
        )
        #expect(result.map(\.name) == ["Living Room Lamp", "Hall Motion", "Front Door", "Bedroom Climate"])
    }
}
