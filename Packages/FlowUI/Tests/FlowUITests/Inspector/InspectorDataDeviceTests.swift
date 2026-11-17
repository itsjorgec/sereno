// InspectorDataDeviceTests — the inspector's device list follows the Home (D-87, D-88, D-94): renames, room and
// reachability changes, added and removed devices reach the form; sensor readings reach only an open picker's
// feed; a device that leaves keeps its last name; the import banner line.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@MainActor
@Suite("Inspector device list follows the Home")
struct InspectorDataDeviceTests {
    private let lamp = DeviceFixtures.lamp
    private let motion = DeviceFixtures.motion

    private func loaded() -> InspectorData {
        let data = InspectorData(coalesce: .seconds(60))
        data.replace([lamp, motion])
        return data
    }

    private func device(_ data: InspectorData, _ id: DeviceID) -> Device? {
        data.devices.first { $0.id == id }
    }

    @Test("A sensor reading never changes what the form reads; a closed picker gets nothing")
    func readingsLeaveTheFormAlone() {
        let data = loaded()
        let before = data.devices
        data.handle(.stateChanged(device: lamp.id, capability: .brightness, value: 10, previous: 60, at: Date()))
        data.flush()
        #expect(data.devices == before)
        #expect(data.feed.devices.isEmpty, "no picker is open")
    }

    @Test("An open picker gets the live list at once, then each reading after the coalescing window")
    func feedWhileWatched() {
        let data = loaded()
        data.feed.watch()
        #expect(data.feed.devices.count == 2)
        data.handle(.stateChanged(device: lamp.id, capability: .brightness, value: 10, previous: 60, at: Date()))
        #expect(data.feed.devices.first { $0.id == lamp.id }?.value(of: .brightness) == 60, "coalesced")
        data.flush()
        #expect(data.feed.devices.first { $0.id == lamp.id }?.value(of: .brightness) == 10)
        #expect(device(data, lamp.id)?.value(of: .brightness) == 60, "the form still does not rebuild")
        data.feed.unwatch()
        data.handle(.stateChanged(device: lamp.id, capability: .brightness, value: 20, previous: 10, at: Date()))
        data.flush()
        #expect(data.feed.devices.first { $0.id == lamp.id }?.value(of: .brightness) == 10, "closed again")
        #expect(!data.feed.isWatched)
    }

    @Test("Rename, room change, reachability, an added and a removed device reach the form")
    func structuralChanges() {
        let data = loaded()
        var renamed = lamp
        renamed.name = "Reading Lamp"
        renamed.room = "Study"
        data.handle(.deviceAdded(renamed))
        #expect(device(data, lamp.id)?.name == "Living Room Lamp", "published once per window")
        data.flush()
        #expect(device(data, lamp.id)?.name == "Reading Lamp")
        #expect(device(data, lamp.id)?.room == "Study")

        let when = Date(timeIntervalSince1970: 5000)
        data.handle(.reachabilityChanged(device: motion.id, reachable: false, at: when))
        data.flush()
        #expect(device(data, motion.id)?.reachable == false)
        #expect(device(data, motion.id)?.lastSeen == when)

        data.handle(.deviceAdded(DeviceFixtures.lock))
        data.handle(.deviceRemoved(motion.id))
        data.flush()
        #expect(Set(data.devices.map(\.id)) == [lamp.id, DeviceFixtures.lock.id])
        #expect(data.knownNames[motion.id.rawValue] == "Hall Motion", "D-94: the last known name")
        let display = DeviceFieldDisplay.make(
            selection: [motion.id.rawValue], devices: data.devices, lastKnownName: { data.knownNames[$0] }
        )
        #expect(display.title == "Hall Motion" && display.detail == "left this Home")

        data.handle(.deviceAdded(motion))
        data.flush()
        #expect(data.knownNames[motion.id.rawValue] == nil, "it is back")
    }

    @Test("Events for devices the Home does not have and backend changes cost nothing")
    func ignored() {
        let data = loaded()
        let before = data.devices
        let stranger = DeviceFixtures.id(99)
        data.handle(.stateChanged(device: stranger, capability: .onOff, value: true, previous: nil, at: Date()))
        data.handle(.reachabilityChanged(device: stranger, reachable: false, at: Date()))
        data.handle(.deviceRemoved(stranger))
        data.handle(.backendStateChanged(backend: "homekit", state: .connected))
        data.flush()
        #expect(data.devices == before && data.knownNames.isEmpty)
    }

    @Test("Follows a real hub on the simulated backend: rename, room, reachability, added, removed")
    func followsHub() async throws {
        let backend = SimulatedBackend(id: "homekit", devices: [lamp, motion])
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let data = InspectorData(coalesce: .milliseconds(1))
        let stream = await hub.events()
        await data.replace(hub.devices())
        let task = Task { await data.follow(stream) }
        defer { task.cancel() }

        var renamed = lamp
        renamed.name = "Reading Lamp"
        renamed.room = "Study"
        await backend.simulate(.deviceAdded(renamed))
        try await UITest.waitUntil("the rename") { device(data, lamp.id)?.name == "Reading Lamp" }
        #expect(device(data, lamp.id)?.room == "Study")

        await backend.setReachable(motion.id, false)
        try await UITest.waitUntil("reachability") { device(data, motion.id)?.reachable == false }

        await backend.simulate(.deviceAdded(DeviceFixtures.lock))
        try await UITest.waitUntil("the added device") { device(data, DeviceFixtures.lock.id) != nil }

        await backend.simulate(.deviceRemoved(motion.id))
        try await UITest.waitUntil("the removal") { device(data, motion.id) == nil }
        #expect(data.knownNames[motion.id.rawValue] == "Hall Motion")

        data.feed.watch()
        await backend.simulate(.stateChanged(
            device: lamp.id, capability: .brightness, value: 15, previous: 60, at: Date()
        ))
        try await UITest.waitUntil("the reading in the open picker") {
            data.feed.devices.first { $0.id == lamp.id }?.value(of: .brightness) == 15
        }
        #expect(device(data, lamp.id)?.value(of: .brightness) != 15, "the form did not rebuild for it")
    }

    @Test("D-94: a missing device of the open Flow is named by the provider when one is set")
    func lastKnownNameHook() async {
        let data = loaded()
        let gone = "homekit:GONE:S"
        let flow = Flow(
            slug: "hall", name: "Hall",
            actions: [
                Action(
                    slug: "lamp", type: .deviceAction, name: "Lamp",
                    config: ["device_ids": [.string(gone), .string(lamp.id.rawValue)], "capability": "on_off"],
                    position: Point(x: 0, y: 0)
                ),
            ],
            edges: []
        )
        await data.resolveLastKnownNames(for: flow)
        #expect(data.knownNames.isEmpty, "no provider set")
        data.lastKnownName = { id in id == gone ? "Hall Lamp" : "wrong" }
        await data.resolveLastKnownNames(for: flow)
        #expect(data.knownNames == [gone: "Hall Lamp"], "only the missing one is asked for")
    }
}

@Suite("Inspector problems: an import's open device (D-94, D-137)")
struct InspectorProblemsDeviceTests {
    @Test("The field's sentence is one problem on the Device field, drawn by its control, never twice")
    func openDevice() {
        let problems = InspectorProblems(
            issues: [], action: "lamp", type: .deviceAction,
            config: ["device_id": "$device.porch_lamp", "capability": "on_off"]
        )
        #expect(problems.problems.map(\.text) == [DeviceFieldText.importLine(ref: "porch_lamp")])
        #expect(problems.problems.first?.placement == .byControl)
        #expect(problems.firstFieldKey == "device_id")
        #expect(problems.messages(forKeys: ["device_id"]).isEmpty, "the device field's own line shows it")
        #expect(problems.fieldless.isEmpty)
        #expect(!problems.problems.contains { $0.text.contains("Unmapped") })
        #expect(InspectorProblems(
            issues: [], action: "lamp", type: .deviceAction, config: ["device_id": "homekit:A:S"]
        ).isEmpty)
    }
}
