// SectionDialogsTests — the Devices and Data models live for the window (D-101), so leaving a section must take its
// sheets with it: Add device, the Create Flow draft and the log-exclusion confirmation; the Data sheet, file picker
// and save panel. Otherwise the sheet is up again on return and Back into the section lands blocked.

import DeviceKit
import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@Suite("Leaving a section closes its sheets (D-101)", .timeLimit(.minutes(1)))
@MainActor
struct SectionDialogsTests {
    @Test("Devices: stop() closes Add device, the Create Flow sheet and the exclusion confirmation")
    func devicesSheetsClose() async throws {
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "homekit", devices: DeviceFixtures.all))
        await hub.connectAll()
        let devices = try DevicesModel(
            hubProvider: { hub },
            defaults: UITest.defaults(),
            pollInterval: .milliseconds(5)
        )
        devices.start()
        await devices.waitUntilLoaded()
        devices.open(DeviceFixtures.lamp.id)
        devices.showsAddDevice = true
        devices.flowDraft = DeviceFlowDraft(device: DeviceFixtures.lamp, capability: .brightness)
        devices.exclusionPrompt = .brightness
        devices.stop()
        #expect(!devices.showsAddDevice)
        #expect(devices.flowDraft == nil)
        #expect(devices.exclusionPrompt == nil)
        #expect(devices.openedID == DeviceFixtures.lamp.id, "the page itself is a place and stays")
    }

    @Test("Back into Devices after leaving with Add device up is not blocked")
    func backIntoDevicesNotBlocked() async throws {
        let app = try AppModel(
            runtime: UITest.runtime(), defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
        app.selectedSection = .devices
        try await UITest.waitUntil("Devices recorded") { app.navigation.current == .devicesTable }
        app.devicesModel.showsAddDevice = true
        app.selectedSection = .flows // the sidebar takes the user away; the view disappears
        app.devicesModel.stop()
        try await UITest.waitUntil("Flows recorded") { app.navigation.current == .flow(nil) }
        app.navigate(.back)
        #expect(app.selectedSection == .devices)
        #expect(!app.isNavigationBlocked, "no sheet came back with the section")
    }

    @Test("Data: stop() closes the sheet, the file picker and the save panel")
    func dataSheetsClose() async throws {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        let model = try DataModel(runtime: nil, tables: database.userTables, defaults: UITest.defaults())
        await model.start()
        await model.open("readings")
        model.sheet = .deleteRows
        model.isImporting = true
        model.pendingExport = DataExport(data: Data(), filename: "readings.csv", format: .csv)
        model.stop()
        #expect(model.sheet == nil)
        #expect(!model.isImporting)
        #expect(model.pendingExport == nil)
        #expect(model.openTable == "readings", "the table is a place and stays")
    }
}
