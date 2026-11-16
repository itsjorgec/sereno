// CustomCapabilityDevicesTests — a Custom capabilities row opened to its devices (D-135): the nested table's lines
// (name and room as the Devices section shows them, the value as the Last value cell renders it, by device name), the
// open rows kept across sort, search, filters and reloads, and a nested row opening its device's page. Also the sheet's
// footer tooltip and switch text (D-131 note 2026-11-16). Invented devices only.

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Settings — Custom capabilities device table (D-135)")
@MainActor
struct CustomCapabilityDevicesTests {
    private static let meterID = "0D5E7A11-3C42-4B8E-9F10-6A2B4C8D0E01"
    private static let quietID = "0D5E7A11-3C42-4B8E-9F10-6A2B4C8D0E02"
    private static var meter: Capability {
        .custom(meterID)
    }

    private static func id(_ index: Int) -> DeviceID {
        DeviceID(backend: "homekit", accessory: "BEEF0000-0000-4000-8000-00000000000\(index)", service: "1")
    }

    private static let shedPlug = Device(
        id: id(1), backend: "homekit", name: "Shed plug", room: "Shed", type: .outlet,
        capabilities: [.onOff, meter], reachable: true, lastSeen: Date(timeIntervalSince1970: 10),
        state: [meter.stringValue: 12.5]
    )
    private static let atticPlug = Device(
        id: id(2), backend: "homekit", name: "attic plug", room: nil, type: .outlet,
        capabilities: [.onOff, meter], reachable: true, lastSeen: Date(timeIntervalSince1970: 20),
        state: [:]
    )
    private static let benchPlug = Device(
        id: id(3), backend: "homekit", name: "Bench plug", room: "Workshop", type: .outlet,
        capabilities: [.onOff, meter], reachable: true, lastSeen: Date(timeIntervalSince1970: 30),
        state: [meter.stringValue: 3]
    )
    private static let devices = [shedPlug, atticPlug, benchPlug]

    private static let meterAlias = CapabilityAlias(
        characteristic: meterID, name: "Draw", unit: "W", kind: .number(min: nil, max: nil, step: nil)
    )
    private static let quietAlias = CapabilityAlias(
        characteristic: quietID, name: "Quiet hours", kind: .toggle
    )

    private final class Opened {
        var calls: [(DeviceID, String)] = []
    }

    private func model(
        named: Bool, opened: Opened = Opened()
    ) async -> (CustomCapabilitiesModel, CapabilityFixtures.FakeService) {
        let listings = named ? [
            CapabilityFixtures.listing(Self.meterAlias),
            CapabilityFixtures.listing(Self.quietAlias),
        ]
            : [CapabilityFixtures.listing(Self.quietAlias)]
        let fake = CapabilityFixtures.FakeService(listings: listings, devices: Self.devices)
        let model = CustomCapabilitiesModel(
            service: fake.service(), now: { UITest.t0 }, showDevice: { opened.calls.append(($0, $1)) }
        )
        await model.refresh()
        return (model, fake)
    }

    @Test("nested lines: by device name; room from the hub's device, as the Devices table says it; value with the unit")
    func namedLines() async throws {
        let (model, _) = await model(named: true)
        let lines = model.deviceRows(of: Self.meterID)
        #expect(lines.map(\.name) == ["attic plug", "Bench plug", "Shed plug"], "case-insensitive, by name")
        #expect(lines.map(\.room) == [DeviceTableListing.noRoom, "Workshop", "Shed"])
        #expect(lines.map(\.value) == [CapabilityValueFormatter.placeholder, "3 W", "12.5 W"])
        #expect(lines.allSatisfy { !$0.isRaw }, "a named row renders through its alias")
        let row = try #require(model.row(Self.meterID))
        #expect(
            lines.last?.value == CustomCapabilityText.value(.number(12.5), alias: row.alias),
            "the Last value cell's rendering, one helper"
        )
    }

    @Test("an unnamed row's values are raw (monospace); a never-seen value reads —, not raw")
    func unnamedLines() async {
        let (model, _) = await model(named: false)
        let lines = model.deviceRows(of: Self.meterID)
        #expect(lines.map(\.value) == [CapabilityValueFormatter.placeholder, "3", "12.5"])
        #expect(lines.map(\.isRaw) == [false, true, true])
    }

    @Test("an alias no device reports has no line; its nested table is the one-line message")
    func noDevice() async {
        let (model, _) = await model(named: true)
        #expect(model.deviceRows(of: Self.quietID).isEmpty)
        let detail = CustomCapabilitiesTable.detail(model.deviceRows(of: Self.quietID))
        #expect(detail.items.isEmpty)
        #expect(detail.emptyMessage == "No device reports this characteristic now.")
    }

    @Test("a device the listing names but the hub does not: the listing's name and — for the room")
    func listedOnly() {
        let ghost = CapabilityAliasDeviceValue(deviceID: Self.id(9), deviceName: "Old plug", value: .number(1))
        let row = CustomCapabilityRow(
            id: Self.meterID, alias: Self.meterAlias, homeKitName: nil, devices: [ghost], lastValue: nil,
            metadata: nil, isReadOnly: false
        )
        let lines = CustomCapabilitiesListing.deviceRows(of: row, devices: [])
        #expect(lines.map(\.name) == ["Old plug"])
        #expect(lines.map(\.room) == [CapabilityValueFormatter.placeholder])
        #expect(lines.map(\.value) == ["1 W"])
    }

    @Test("the nested table: Device · Room · Value, ids are the devices' raw ids, raw values in monospace")
    func detailColumns() async {
        let (model, _) = await model(named: false)
        let detail = CustomCapabilitiesTable.detail(model.deviceRows(of: Self.meterID))
        #expect(detail.columns.map(\.title) == ["Device", "Room", "Value"])
        #expect(detail.items.map(\.id) == [Self.id(2), Self.id(3), Self.id(1)].map(\.rawValue))
        #expect(detail.items[1].cells[2] == SectionGridDetail.Cell(text: "3", isMonospaced: true))
        #expect(detail.items[0].cells[2].style == .tertiary, "— never seen")
        #expect(detail.items[1].spoken == "Bench plug, Workshop, 3")
    }

    @Test("open rows: closed at first, kept across sort, search, filters and the aliases-changed reload")
    func keptOpen() async {
        let (model, fake) = await model(named: true)
        #expect(model.expandedIDs.isEmpty)
        model.expandedIDs = [Self.meterID]
        model.setGridSort(SectionGridSort(column: "devices", ascending: false))
        model.search = "draw"
        model.filters = [RowFilter(column: "devices", op: .ge, value: "1")]
        fake.listings = [CapabilityFixtures.listing(Self.meterAlias)]
        await model.refresh()
        #expect(model.expandedIDs == [Self.meterID])
        #expect(model.visibleRows.map(\.id) == [Self.meterID])
    }

    @Test("open rows live for the window: a new pane model from the same AppModel starts with the rows left open")
    func keptForTheWindow() throws {
        let app = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults())
        let first = CustomCapabilitiesModel.live(app: app)
        #expect(first.expandedIDs.isEmpty, "closed on first show")
        first.expandedIDs.insert(Self.meterID)
        first.expandedIDs.insert(Self.quietID)
        first.expandedIDs.remove(Self.quietID)
        #expect(app.customCapabilitiesExpanded == [Self.meterID], "every toggle is written to the window")
        // Back from a device page builds the pane, and its model, again.
        let second = CustomCapabilitiesModel.live(app: app)
        #expect(second.expandedIDs == [Self.meterID])
        let other = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults())
        #expect(CustomCapabilitiesModel.live(app: other).expandedIDs.isEmpty, "another window starts closed")
    }

    @Test("↩ on a nested row opens that device's page with its name and keeps the row selected")
    func opensDevice() async {
        let opened = Opened()
        let (model, _) = await model(named: true, opened: opened)
        model.openDevice(Self.id(3), under: Self.meterID)
        #expect(opened.calls.map(\.0) == [Self.id(3)])
        #expect(opened.calls.map(\.1) == ["Bench plug"])
        #expect(model.selection == Self.meterID)
    }

    @Test("VoiceOver count: no devices, 1 device, N devices")
    func spokenCount() {
        #expect(CustomCapabilityText.deviceCount(0) == "no devices")
        #expect(CustomCapabilityText.deviceCount(1) == "1 device")
        #expect(CustomCapabilityText.deviceCount(4) == "4 devices")
    }

    @Test("sheet footer: the tooltip holds the whole Used-by line and the Flows; the switches read On / Off")
    func sheetFooterAndSwitch() {
        let names = ["Shed plug", "Bench plug", "Shed plug"]
        #expect(CustomCapabilitySheetText.usedByTooltip(names, flowNames: [])
            == "Used by: Shed plug ×2, Bench plug")
        #expect(CustomCapabilitySheetText.usedByTooltip(names, flowNames: ["Night", "Shed fan"])
            == "Used by: Shed plug ×2, Bench plug · 2 Flows: Night, Shed fan")
        #expect(CustomCapabilitySheetText.switchState(true) == "On")
        #expect(CustomCapabilitySheetText.switchState(false) == "Off")
    }
}
