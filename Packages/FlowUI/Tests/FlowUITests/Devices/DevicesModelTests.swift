import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@MainActor
struct DevicesModelTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "devices-tests-\(UUID().uuidString)") ?? UserDefaults()
    }

    private func model(
        backend: any DeviceBackend, verifyDelay: Duration = .milliseconds(20)
    ) async -> DevicesModel {
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub }, defaults: defaults(), pollInterval: .milliseconds(5), verifyDelay: verifyDelay
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    private func simulated() -> SimulatedBackend {
        SimulatedBackend(id: "homekit", devices: DeviceFixtures.all)
    }

    @Test func loadsDevicesAndFilters() async {
        let model = await model(backend: simulated())
        #expect(model.devices.count == 4)
        model.searchText = "motion"
        #expect(model.visibleDevices.map(\.name) == ["Hall Motion"])
        model.searchText = ""
        model.tableFilters = [RowFilter(column: "room", op: .equals, value: "Bedroom")]
        #expect(model.visibleDevices.count == 1)
        model.tableFilters = []
        model.toggleSort(.name)
        #expect(model.sortAscending == false)
        #expect(model.visibleDevices.first?.name == "Living Room Lamp")
        model.toggleSort(.room)
        #expect(model.sortColumn == .room && model.sortAscending)
    }

    @Test func liveEventsUpdateValuesAndReachability() async {
        let model = await model(backend: simulated())
        let id = DeviceFixtures.lamp.id
        let when = Date(timeIntervalSince1970: 9999)
        model.handle(.stateChanged(device: id, capability: .brightness, value: 10, previous: 60, at: when))
        #expect(model.value(of: .brightness, on: id) == .number(10))
        #expect(model.devices.first { $0.id == id }?.lastSeen == when)
        model.handle(.reachabilityChanged(device: id, reachable: false, at: when))
        #expect(model.devices.first { $0.id == id }?.reachable == false)
        model.handle(.deviceRemoved(id))
        #expect(model.devices.count == 3)
    }

    @Test func unreachableChipFiltersOnlyWhileSomethingIsUnreachable() async {
        let model = await model(backend: simulated())
        #expect(model.unreachableCount == 1)
        #expect(!model.isNarrowed)
        model.unreachableOnly = true
        #expect(model.showsOnlyUnreachable && model.isNarrowed)
        #expect(model.visibleDevices.map(\.name) == ["Bedroom Climate"])
        let when = Date(timeIntervalSince1970: 9999)
        model.handle(.reachabilityChanged(device: DeviceFixtures.lamp.id, reachable: false, at: when))
        #expect(model.unreachableCount == 2 && model.visibleDevices.count == 2)
        model.handle(.reachabilityChanged(device: DeviceFixtures.lamp.id, reachable: true, at: when))
        model.handle(.reachabilityChanged(device: DeviceFixtures.climate.id, reachable: true, at: when))
        // At zero the chip leaves and comes back off.
        #expect(model.unreachableCount == 0 && !model.unreachableOnly)
        #expect(model.visibleDevices.count == 4)
    }

    @Test func otherAccessoriesCloseTheTableCollapsedAndOpenOnAMatch() async {
        let model = await model(backend: SimulatedBackend(
            id: "homekit",
            devices: DeviceFixtures.all + [DeviceFixtures.hub]
        ))
        #expect(!model.otherAccessoriesExpanded)
        #expect(model.visibleGroups.main.count == 4)
        #expect(model.visibleGroups.other.map(\.name) == ["Aqara Hub"])
        model.searchText = "lamp"
        #expect(!model.otherAccessoriesExpanded)
        // HomeKit's name for one of its characteristics finds it.
        model.searchText = "security system"
        #expect(model.otherAccessoriesExpanded)
        #expect(model.visibleGroups.main.isEmpty && model.visibleGroups.other.count == 1)
        model.otherAccessoriesExpanded = false
        model.searchText = ""
        #expect(!model.otherAccessoriesExpanded)
        model.tableFilters = [RowFilter(column: "room", op: .equals, value: "Living Room")]
        #expect(model.otherAccessoriesExpanded)
    }

    /// D-104: a Capability filter narrows and leads the cells, and never changes the sort.
    @Test func capabilityFilterNarrowsAndLeadsWithoutSorting() async {
        let model = await model(backend: SimulatedBackend(
            id: "homekit",
            devices: DeviceFixtures.all + [DeviceFixtures.hub]
        ))
        model.toggleSort(.room)
        model.tableFilters = [RowFilter(column: "capability", op: .equals, value: "Brightness")]
        #expect(model.sortColumn == .room && model.sortAscending, "a filter never changes the sort")
        #expect(model.visibleDevices.map(\.name) == ["Living Room Lamp"])
        #expect(model.isNarrowed)
        #expect(model.leadCapability == .brightness)
        model.tableFilters = [RowFilter(column: "capability", op: .notEquals, value: "Brightness")]
        #expect(model.leadCapability == nil)
        #expect(model.sortColumn == .room)
        model.tableFilters = []
        #expect(model.leadCapability == nil)
        #expect(model.visibleDevices.count == 5)
    }

    @Test func narrowLayoutFollowsTheMeasuredWidth() {
        let model = DevicesModel(hubProvider: { nil }, defaults: defaults())
        #expect(!model.isNarrow)
        model.tableWidth = 1000
        #expect(model.isNarrow)
        model.tableWidth = 1300
        #expect(!model.isNarrow)
    }

    @Test func selectionClearsWhenTheDeviceIsRemoved() async {
        let model = await model(backend: simulated())
        model.selectedID = DeviceFixtures.motion.id
        #expect(model.selectedDevice?.name == "Hall Motion")
        model.handle(.deviceRemoved(DeviceFixtures.motion.id))
        #expect(model.selectedID == nil)
    }

    @Test func writeIsVerifiedByTheNotificationOrTheReadBack() async {
        let model = await model(backend: simulated())
        let id = DeviceFixtures.lamp.id
        await model.write(.brightness, 30, to: id)
        if case .verified = model.state(of: .brightness, on: id) {} else {
            Issue.record("expected verified, got \(model.state(of: .brightness, on: id))")
        }
        #expect(model.value(of: .brightness, on: id) == .number(30))
    }

    @Test func silentBackendIsConfirmedByTheReadBack() async {
        let model = await model(backend: SilentBackend(devices: DeviceFixtures.all))
        let id = DeviceFixtures.lamp.id
        await model.write(.onOff, false, to: id)
        #expect(model.state(of: .onOff, on: id) == .verified(value: .bool(false)))
    }

    @Test func readBackThatDiffersIsNotVerified() async {
        let backend = SilentBackend(devices: DeviceFixtures.all)
        await backend.configure(applyWrites: false)
        let model = await model(backend: backend)
        let id = DeviceFixtures.lamp.id
        await model.write(.onOff, false, to: id)
        #expect(model.state(of: .onOff, on: id) == .notVerified(readBack: .bool(true)))
    }

    @Test func failedWriteReportsAndNeverVerifies() async {
        let backend = SilentBackend(devices: DeviceFixtures.all)
        await backend.configure(failWrites: true)
        let model = await model(backend: backend)
        let id = DeviceFixtures.lamp.id
        await model.write(.onOff, false, to: id)
        #expect(model.state(of: .onOff, on: id) == .failed("Device is unreachable."))
    }

    @Test func validationRejectsBadValuesAndUnwritableCapabilities() async {
        let model = await model(backend: simulated())
        let id = DeviceFixtures.lamp.id
        await model.write(.brightness, 500, to: id)
        #expect(model.state(of: .brightness, on: id) == .failed("Invalid value."))
        await model.write(.temperature, 20, to: DeviceFixtures.climate.id)
        #expect(model.state(of: .temperature, on: DeviceFixtures.climate.id) == .failed("Not writable."))
    }

    @Test func unreachableDevicesAreNotWritten() async {
        let model = await model(backend: simulated())
        await model.write(.onOff, true, to: DeviceFixtures.climate.id)
        #expect(model.state(of: .onOff, on: DeviceFixtures.climate.id) == .failed("Device is unreachable."))
    }

    @Test func otherAccessoriesOpenOrClosedIsRememberedButASearchOpeningIsNot() async {
        let store = defaults()
        let model = DevicesModel(hubProvider: { nil }, defaults: store)
        #expect(!model.otherAccessoriesExpanded)
        model.otherAccessoriesExpanded = true
        #expect(store.bool(forKey: DevicesModel.otherAccessoriesKey))
        #expect(DevicesModel(hubProvider: { nil }, defaults: store).otherAccessoriesExpanded)
        model.otherAccessoriesExpanded = false
        #expect(!DevicesModel(hubProvider: { nil }, defaults: store).otherAccessoriesExpanded)

        // A search that opens the group on a match does not change what is remembered.
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "homekit", devices: DeviceFixtures.all + [DeviceFixtures.hub]))
        await hub.connectAll()
        let live = DevicesModel(hubProvider: { hub }, defaults: store, pollInterval: .milliseconds(5))
        live.start()
        await live.waitUntilLoaded()
        live.searchText = "security system"
        #expect(live.otherAccessoriesExpanded)
        #expect(!store.bool(forKey: DevicesModel.otherAccessoriesKey))
        live.stop()
    }

    @Test func healthComesFromTheStatus() {
        var status = RuntimeStatus()
        status.backendStates[DeviceKit.homeKitBackendID] = .connected
        status.deviceCount = 3
        let model = DevicesModel(hubProvider: { nil }, status: { status }, defaults: defaults())
        #expect(model.healthSummary.label == "Connected · 3 devices")
        #expect(model.backendState == .connected)
    }
}
