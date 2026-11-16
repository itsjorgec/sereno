import DeviceKit
import FlowEngine
import FlowStore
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
            .name(of: .custom("vendor.x"), on: DeviceFixtures.climate) == "Characteristic VENDOR.X")
        #expect(DeviceLabels.name(of: .humidity, on: climate) == "Humidity")
        let draft = DeviceFlowDraft(device: climate, capability: .custom("vendor.x"))
        #expect(draft.action().name == "Bedroom Climate · Air Pressure")
    }

    /// What the removed Room and Type menus did, as Filter chips (D-104).
    @Test func roomAndTypeChipsCombine() {
        let bedroom = RowFilter(column: "room", op: .equals, value: "Bedroom")
        let sensors = RowFilter(column: "type", op: .equals, value: DeviceLabels.typeName(.sensor))
        let lights = RowFilter(column: "type", op: .equals, value: DeviceLabels.typeName(.light))
        let noRoom = RowFilter(column: "room", op: .equals, value: DeviceTableListing.noRoom)
        #expect(DeviceTableListing.filter(all, filters: [bedroom]).count == 1)
        #expect(DeviceTableListing.filter(all, filters: [noRoom]).map(\.name) == ["Front Door"])
        #expect(DeviceTableListing.filter(all, filters: [sensors]).count == 2)
        #expect(DeviceTableListing.filter(all, filters: [bedroom, lights]).isEmpty)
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
        let hallway = RowFilter(column: "room", op: .equals, value: "Hallway")
        #expect(DeviceTableListing.filter(all, unreachableOnly: true, filters: [hallway]).isEmpty)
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

    /// What the removed Capability menu did, as a Filter chip (D-104).
    @Test func capabilityChipKeepsDevicesThatHaveIt() {
        func named(_ value: String) -> [String] {
            DeviceTableListing.filter(all, filters: [RowFilter(column: "capability", op: .equals, value: value)])
                .map(\.name)
        }
        #expect(named("Battery") == ["Hall Motion"])
        #expect(named("CO₂").isEmpty)
    }

    @Test func aLeadingCapabilitySortsItsColumnByValue() {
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
        let battery = RowFilter(column: "capability", op: .equals, value: "Battery")
        let query = DeviceQuery(filters: [battery], sortColumn: .readings)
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

    @Test func aLeadBelongsToTheColumnThatHoldsIt() {
        #expect(DeviceReadingSort.holds(.controls, .brightness))
        #expect(DeviceReadingSort.holds(.readings, .battery))
        #expect(DeviceReadingSort.holds(.readings, .custom("vendor.x")))
        // A lead in the other column leaves this one sorting by its own leading reading.
        let key = DeviceReadingSort.key(DeviceFixtures.lamp, column: .controls, lead: .battery)
        #expect(key.rank == 0 && key.value == .number(1))
    }

    @Test func visibleSearchesThenSorts() {
        let result = DeviceTableListing.visible(
            all, query: DeviceQuery(search: "o", sortColumn: .name, ascending: false)
        )
        #expect(result.map(\.name) == ["Living Room Lamp", "Hall Motion", "Front Door", "Bedroom Climate"])
    }

    @Test("D-132: the Readings cell holds \"<Name> <value> <unit>\"; unnamed and hidden customs are absent")
    func readingsCellWithAliases() {
        let plug = DeviceFixtures.aliased(DeviceFixtures.tvPlug, [DeviceFixtures.consumption])
        #expect(DeviceTableListing.filterValue(of: plug, column: "readings")
            == .list(texts: ["Power state On", "Consumption 42.6 W"], keys: ["Power state", "Consumption"]))
        #expect(
            DeviceTableListing.filterValue(of: DeviceFixtures.tvPlug, column: "readings")
                == .list(texts: ["Power state On"], keys: ["Power state"]),
            "no alias: no custom, no count"
        )
        let hidden = DeviceFixtures.aliased(DeviceFixtures.tvPlug, [{
            var alias = DeviceFixtures.consumption
            alias.hidden = true
            return alias
        }()])
        #expect(DeviceTableListing.filterValue(of: hidden, column: "readings")
            == .list(texts: ["Power state On"], keys: ["Power state"]))
        let sensor = DeviceFixtures.aliased(DeviceFixtures.ambientSensor, [DeviceFixtures.ambient])
        #expect(
            DeviceTableListing.filterValue(of: sensor, column: "readings")
                == .list(texts: ["Temperature 21.4 °C", "Battery 86%"], keys: ["Temperature", "Battery"]),
            "a treated alias reads where Temperature would"
        )
        #expect(!DeviceTableListing.isOtherAccessory(sensor))
    }
}
