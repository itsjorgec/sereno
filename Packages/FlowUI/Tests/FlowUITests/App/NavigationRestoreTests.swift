// NavigationRestoreTests — what Back / Forward record about their own reopening (D-101): reopening a place is never
// a new visit, even when what it shows differs from the entry ("Flows with none open" while a Flow is open), and a
// device page that left the Home while Devices was hidden falls back to the table without clearing Forward. Every
// wait is bounded.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@Suite("Back and Forward reopen without recording (D-101)", .timeLimit(.minutes(1)))
@MainActor
struct NavigationRestoreTests {
    private func makeApp() throws -> AppModel {
        try AppModel(
            runtime: UITest.runtime(), defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
    }

    private func settle(_ app: AppModel, at place: NavigationPlace) async throws {
        try await UITest.waitUntil("the history to record \(place)") { app.navigation.current == place }
    }

    /// Lets every record already scheduled run.
    private func drain() async {
        for _ in 0 ..< 20 {
            await Task.yield()
        }
    }

    @Test("status item Settings… at launch, then Back: Forward still returns to Settings")
    func settingsAtLaunchThenBack() async throws {
        let app = try makeApp()
        let flow = Flow(slug: "evening", name: "Evening")
        app.showSettings()
        try await settle(app, at: .settings(.general))
        // The launch then restores the remembered Flow without leaving Settings (`AppModel.load`).
        app.flows = [flow]
        app.loadState = .loaded
        app.open(flow.id)
        app.selectedSection = .settings
        await drain()
        #expect(app.navigation.entries == [.flow(nil), .settings(.general)])
        app.navigate(.back)
        #expect(app.selectedSection == .flows && app.openFlowID == flow.id)
        try await settle(app, at: .flow(flow.id))
        await drain()
        #expect(app.navigation.current == .flow(flow.id), "the entry reads what is on screen")
        #expect(app.forwardPlace == .settings(.general), "reopening Flows is not a new visit")
        #expect(app.navigationLabel(.forward) == "Forward to General settings")
        app.navigate(.forward)
        #expect(app.selectedSection == .settings)
    }

    @Test("the first Flow created from Devices, then Back, Back: Forward still returns to Devices")
    func firstFlowFromDevicesThenBack() async throws {
        let app = try makeApp()
        app.selectedSection = .devices
        try await settle(app, at: .devicesTable)
        let flow = Flow(slug: "lamp", name: "Lamp on")
        app.flows = [flow]
        app.loadState = .loaded
        app.open(flow.id) // `createFlow(from:)` opens what it created
        try await settle(app, at: .flow(flow.id))
        #expect(app.navigation.entries == [.flow(nil), .devicesTable, .flow(flow.id)])
        app.navigate(.back)
        try await settle(app, at: .devicesTable)
        app.navigate(.back)
        #expect(app.selectedSection == .flows)
        try await settle(app, at: .flow(flow.id))
        await drain()
        #expect(app.forwardPlace == .devicesTable)
        #expect(app.navigation.entries.count == 3, "nothing added, nothing cleared")
    }

    @Test("a device that left the Home while Devices was hidden: Back falls back to the table, Forward kept")
    func deviceGoneWhileHidden() async throws {
        let app = try makeApp()
        let den = NavigationScenarioTests.den
        let backend = SimulatedBackend(id: "homekit", devices: DeviceFixtures.all + [den])
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let devices = try DevicesModel(
            hubProvider: { hub },
            defaults: UITest.defaults(),
            pollInterval: .milliseconds(5)
        )
        app.devicesModel = devices
        devices.start()
        await devices.waitUntilLoaded()
        app.selectedSection = .devices
        try await settle(app, at: .devicesTable)
        devices.open(den.id)
        try await settle(app, at: .device(den.id))
        app.selectedSection = .credentials
        devices.stop() // the Devices view disappears
        try await settle(app, at: .credentials)
        // Den leaves the Home while Devices is hidden: the stopped model still lists it.
        await backend.simulate(.deviceRemoved(den.id))
        try await UITest.waitUntil("the hub to drop Den") { await hub.device(den.id) == nil }
        #expect(app.isAvailable(.device(den.id)), "a stopped section cannot know yet")
        app.navigate(.back)
        devices.start() // the Devices view appears again and lists the Home
        await devices.waitUntilLoaded()
        #expect(devices.openedID == nil, "the page bounced to the table")
        try await settle(app, at: .devicesTable)
        await drain()
        #expect(!app.navigation.entries.contains(.device(den.id)), "the dead entry is dropped")
        #expect(app.forwardPlace == .credentials, "the bounce is part of Back, not a new visit")
        #expect(app.navigation.entries == [.flow(nil), .devicesTable, .credentials])
        devices.stop()
    }

    @Test("reopening a place exactly as recorded adds nothing and keeps Forward")
    func plainRestoreKeepsForward() async throws {
        let app = try makeApp()
        app.selectedSection = .credentials
        try await settle(app, at: .credentials)
        app.showSettings(pane: "homekit")
        try await settle(app, at: .settings(.homekit))
        app.navigate(.back)
        await drain()
        #expect(app.navigation.entries == [.flow(nil), .credentials, .settings(.homekit)])
        #expect(app.forwardPlace == .settings(.homekit))
    }
}
