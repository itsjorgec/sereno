// NavigationScenarioTests — Back / Forward on the window's model (D-101): the owner's scenario (Devices → Den Lights
// → View history in Data → Back, Back, Forward, Forward), filter edits kept in their entry, previous / next device
// replacing the entry, a deleted Flow skipped, the palette standing Back down, and the menu and mouse paths. Every
// wait is bounded (`UITest.waitUntil`, 3 s) and waits for the recorded place itself.

import DeviceKit
import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@Suite("Back and Forward (D-101)")
@MainActor
struct NavigationScenarioTests {
    static let den = Device(
        id: DeviceFixtures.id(9), backend: "homekit", name: "Den Lights", room: "Den", type: .light,
        capabilities: [.onOff, .brightness], reachable: true, lastSeen: nil, state: ["on_off": true, "brightness": 40]
    )

    private func makeApp(services: (any HostServices)? = nil) async throws -> AppModel {
        let app = try AppModel(
            runtime: UITest.runtime(), services: services, defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "homekit", devices: DeviceFixtures.all + [Self.den]))
        await hub.connectAll()
        let devices = try DevicesModel(
            hubProvider: { hub }, defaults: UITest.defaults(), pollInterval: .milliseconds(5)
        )
        devices.start()
        await devices.waitUntilLoaded()
        app.devicesModel = devices
        return app
    }

    /// Waits until the history has recorded `place` as the one shown.
    private func settle(_ app: AppModel, at place: NavigationPlace) async throws {
        try await UITest.waitUntil("the history to record \(place)") { app.navigation.current == place }
    }

    private func dataTable(_ app: AppModel) throws -> DataPlace {
        guard case let .dataTable(place) = app.navigation.current else {
            Issue.record("not on a Data table: \(app.navigation.current)")
            throw CancellationError()
        }
        return place
    }

    @Test("Devices → Den Lights → View history → Back, Back, Forward, Forward")
    func ownersScenario() async throws {
        let app = try await makeApp()
        let devices = app.devicesModel
        app.selectedSection = .devices
        try await settle(app, at: .devicesTable)
        devices.searchText = "Li" // the table as the user left it
        devices.open(Self.den.id)
        try await settle(app, at: .device(Self.den.id))
        app.showHistory(of: .brightness, on: Self.den)
        try await UITest.waitUntil("the Data table to be recorded") {
            if case .dataTable = app.navigation.current {
                true
            } else {
                false
            }
        }
        #expect(try dataTable(app).filters.map(\.filter.value) == [Self.den.id.rawValue, "brightness"])
        #expect(app.navigationLabel(.back) == "Back to Den Lights")
        #expect(app.navigationLabel(.forward) == "Forward")

        app.navigate(.back)
        #expect(app.selectedSection == .devices)
        #expect(devices.openedID == Self.den.id)
        #expect(app.navigationLabel(.forward) == "Forward to Device events")
        #expect(app.navigationLabel(.back) == "Back to Devices")

        app.navigate(.back)
        #expect(app.selectedSection == .devices)
        #expect(devices.openedID == nil)
        #expect(devices.searchText == "Li", "the table comes back as it was left")
        #expect(devices.selectedID == Self.den.id)

        app.navigate(.forward)
        #expect(devices.openedID == Self.den.id)

        app.navigate(.forward)
        #expect(app.selectedSection == .data)
        #expect(app.dataModel.openTable == BuiltInTable.deviceEvents)
        #expect(app.dataModel.grid.filters.map(\.value) == [Self.den.id.rawValue, "brightness"])
        #expect(app.dataModel.grid.filters.compactMap { app.dataModel.caption(for: $0)?.value }
            == ["Den Lights", "Brightness"])
        #expect(app.forwardPlace == nil)
        try await settle(app, at: app.currentPlace)
        #expect(app.navigation.entries.count == 4, "flows, table, page, data: restoring added nothing")
    }

    @Test("a chip removed after arriving stays removed when Data is reopened, without a new entry")
    func filterEditsAreKept() async throws {
        let app = try await makeApp()
        app.selectedSection = .devices
        app.devicesModel.open(Self.den.id)
        try await settle(app, at: .device(Self.den.id))
        app.showHistory(of: .brightness, on: Self.den)
        // What the Data section does when it shows: take the request in one turn.
        let request = try #require(app.pendingDataOpen)
        app.dataModel.begin(request)
        app.pendingDataOpen = nil
        try await UITest.waitUntil("the Data table to be recorded") {
            if case .dataTable = app.navigation.current {
                true
            } else {
                false
            }
        }
        let count = app.navigation.entries.count
        app.dataModel.grid.filters.removeFirst()
        app.navigate(.back)
        #expect(app.navigation.entries.count == count, "changing filters does not add an entry")
        #expect(app.devicesModel.openedID == Self.den.id)
        app.navigate(.forward)
        #expect(app.dataModel.grid.filters.map(\.value) == ["brightness"])
        #expect(app.dataModel.grid.filters.first.flatMap { app.dataModel.caption(for: $0)?.value } == "Brightness")
    }

    @Test("previous / next device replaces the page's entry, so Back returns to the table")
    func siblingDevices() async throws {
        let app = try await makeApp()
        let devices = app.devicesModel
        app.selectedSection = .devices
        try await settle(app, at: .devicesTable)
        devices.open(DeviceFixtures.motion.id)
        try await settle(app, at: .device(DeviceFixtures.motion.id))
        devices.showNextDevice()
        let next = try #require(devices.openedID)
        try await settle(app, at: .device(next))
        devices.showNextDevice()
        let last = try #require(devices.openedID)
        try await settle(app, at: .device(last))
        #expect(app.navigation.entries == [.flow(nil), .devicesTable, .device(last)])
        app.navigate(.back)
        #expect(devices.openedID == nil)
    }

    @Test("a deleted Flow is skipped and dropped; with nothing before it Back is off")
    func goneFlowSkipped() async throws {
        let app = try await makeApp()
        let first = Flow(slug: "first", name: "First")
        let second = Flow(slug: "second", name: "Second")
        app.flows = [first, second]
        app.loadState = .loaded
        app.open(first.id)
        try await settle(app, at: .flow(first.id))
        app.open(second.id)
        try await settle(app, at: .flow(second.id))
        app.selectedSection = .credentials
        try await settle(app, at: .credentials)
        #expect(app.navigationLabel(.back) == "Back to Second")
        app.flows.removeAll { $0.id == second.id }
        #expect(app.navigationLabel(.back) == "Back to First")
        app.navigate(.back)
        #expect(app.openFlowID == first.id && app.selectedSection == .flows)
        #expect(!app.navigation.entries.contains(.flow(second.id)))
        #expect(app.navigationLabel(.back) == "Back", "the empty Flows the window opened on was replaced by First")
        #expect(app.backPlace == nil)
    }

    @Test("Back and Forward are off while the palette or a sheet is up; the menu items follow")
    func blockedWhileModal() async throws {
        let app = try await makeApp()
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: app))
        #expect(!relay.isEnabled(.back) && !relay.isEnabled(.forward))
        app.selectedSection = .credentials
        try await settle(app, at: .credentials)
        #expect(relay.isEnabled(.back))
        app.palette.request = PaletteRequest()
        #expect(app.backPlace == nil && !relay.isEnabled(.back))
        app.navigate(.back)
        #expect(app.selectedSection == .credentials)
        app.palette.request = nil
        app.selectedSection = .devices
        try await settle(app, at: .devicesTable)
        app.devicesModel.showsAddDevice = true
        #expect(app.backPlace == nil)
        app.devicesModel.showsAddDevice = false
        #expect(relay.perform(.back))
        #expect(app.selectedSection == .credentials)
        #expect(relay.isEnabled(.forward))
    }

    @Test("a mouse's back and forward buttons run the same Back and Forward")
    func mouseButtons() async throws {
        let services = NoHostServices()
        let app = try await makeApp(services: services)
        let button = try #require(services.onNavigationButton)
        app.showSettings(pane: "homekit")
        try await settle(app, at: .settings(.homekit))
        button(.back)
        #expect(app.selectedSection == .flows)
        button(.forward)
        #expect(app.selectedSection == .settings)
        #expect(app.navigationLabel(.back) == "Back to Flows")
    }
}
