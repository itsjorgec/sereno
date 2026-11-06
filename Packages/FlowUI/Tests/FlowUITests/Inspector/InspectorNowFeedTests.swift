// InspectorNowFeedTests — the "Now" line's live value (D-90): while a line shows, a reading of its device and
// capability reaches it after the coalescing window, without republishing the form's device list; a reading that
// repeats the shown value publishes nothing; other devices and capabilities cost nothing; the log is asked once per
// set of devices; and on the simulated backend through a real hub. Also the runtime hookups for the last known name.

import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@MainActor
@Suite("Inspector Now line follows the chosen capability")
struct InspectorNowFeedTests {
    private let lamp = DeviceFixtures.lamp
    private let motion = DeviceFixtures.motion

    private var key: CapabilityNowKey {
        CapabilityNowKey(selection: [lamp.id.rawValue], capability: .brightness)
    }

    private func loaded() -> InspectorData {
        let data = InspectorData(coalesce: .seconds(60))
        data.replace([lamp, motion])
        return data
    }

    private func reading(_ value: JSONValue, _ capability: Capability = .brightness, on id: DeviceID? = nil)
        -> DeviceEvent
    {
        .stateChanged(device: id ?? lamp.id, capability: capability, value: value, previous: nil, at: Date())
    }

    @Test("A shown line gets its value at once, then each change after the window; the device list stays put")
    func followsWhileShown() {
        let data = loaded()
        let devices = data.devices
        data.nowFeed.watch(key)
        #expect(data.nowFeed.line(for: key, now: Date())?.text == "Now 60%")
        data.handle(reading(15))
        #expect(data.nowFeed.line(for: key, now: Date())?.text == "Now 60%", "coalesced")
        data.flush()
        #expect(data.nowFeed.line(for: key, now: Date())?.text == "Now 15%")
        #expect(data.devices == devices, "the form is not rebuilt for a reading")
        #expect(data.feed.devices.isEmpty, "no picker is open")
        data.nowFeed.unwatch(key)
        #expect(data.nowFeed.snapshots[key] == nil)
        data.handle(reading(30))
        data.flush()
        #expect(data.nowFeed.line(for: key, now: Date()) == nil, "not followed once hidden")
    }

    @Test("An answered but empty Home gives the line its empty wording, not Loading (HomeAnswer)")
    func answeredEmptyHome() {
        let data = InspectorData(coalesce: .seconds(60))
        let any = CapabilityNowKey(selection: ["any"], capability: .brightness)
        data.nowFeed.watch(any)
        #expect(data.nowFeed.snapshots[any]?.isLoaded == false, "the Home has not answered")
        #expect(data.nowFeed.line(for: any, now: Date()) == nil)
        data.handle(.backendStateChanged(backend: DeviceKit.homeKitBackendID, state: .connected))
        data.flush()
        #expect(data.nowFeed.snapshots[any]?.isLoaded == true)
        #expect(data.nowFeed.line(for: any, now: Date())?.text == "No device reports Brightness now")
    }

    @Test("A reading that repeats the shown value, or of another device or capability, publishes nothing")
    func publishesOnlyChanges() {
        let data = loaded()
        data.nowFeed.watch(key)
        let before = data.nowFeed.snapshots[key]
        data.handle(reading(60))
        data.handle(reading(true, .onOff))
        data.handle(reading(true, .motion, on: motion.id))
        data.flush()
        #expect(data.nowFeed.snapshots[key] == before)
    }

    @Test("A change seen live moves \"changed\"; the log is asked once for the line's devices")
    func logAnswer() async throws {
        let data = loaded()
        let asked = Asked()
        let then = Date(timeIntervalSinceNow: -3600)
        data.lastChanges = { [lamp] ids in
            await asked.add(ids)
            return [lamp.id: DeviceLastChanges(deviceID: lamp.id, changedAt: ["brightness": then], excluded: [])]
        }
        data.nowFeed.watch(key)
        try await UITest.waitUntil("the log's answer") {
            data.nowFeed.line(for: key, now: Date())?.changed == "changed 1 h ago"
        }
        let at = Date()
        data.handle(.stateChanged(device: lamp.id, capability: .brightness, value: 20, previous: 60, at: at))
        data.flush()
        #expect(data.nowFeed.line(for: key, now: at)?.text == "Now 20% \u{00B7} changed just now")
        #expect(await asked.calls == [[lamp.id]], "one read, not one per reading")
    }

    @Test("With the log off the line has no second half")
    func logOff() async throws {
        let data = loaded()
        data.lastChanges = { _ in nil }
        data.nowFeed.watch(key)
        try await UITest.waitUntil("the log's answer") { data.nowFeed.logs[key] == .off }
        #expect(data.nowFeed.line(for: key, now: Date())?.text == "Now 60%")
    }

    @Test("Any device follows every device that reports the capability")
    func anyDevice() {
        let data = loaded()
        let any = CapabilityNowKey(selection: ["any"], capability: .motion)
        data.nowFeed.watch(any)
        #expect(data.nowFeed.line(for: any, now: Date())?.text == "On 1 device now, all Clear")
        data.handle(reading(true, .motion, on: motion.id))
        data.flush()
        #expect(data.nowFeed.line(for: any, now: Date())?.text == "On 1 device now, all Motion")
    }

    @Test("On the simulated backend through a real hub, without republishing the device list")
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
        let devices = data.devices
        data.nowFeed.watch(key)
        await backend.simulate(.stateChanged(
            device: lamp.id, capability: .brightness, value: 15, previous: 60, at: Date()
        ))
        try await UITest.waitUntil("the reading on the Now line") {
            data.nowFeed.line(for: key, now: Date())?.text == "Now 15%"
        }
        #expect(data.devices == devices, "the device list was not republished")
    }

    @Test("Loading from a runtime sets the last known name and the log's last changes")
    func runtimeHookups() async throws {
        let runtime = UITest.runtime()
        let data = InspectorData()
        let done = Done()
        let task = Task {
            await data.load(runtime: runtime, flow: UITest.chain())
            done.value = true
        }
        // A stopped runtime has no hub, so the load returns at once; bounded rather than awaited.
        try await UITest.waitUntil("the load to return") { done.value }
        task.cancel()
        #expect(data.lastKnownName != nil && data.lastChanges != nil)
        #expect(await data.lastKnownName?("homekit:GONE:S") == nil, "a stopped runtime knows no names")
        #expect(await data.lastChanges?([lamp.id]) == nil, "a stopped runtime has no log")
    }
}

@MainActor
private final class Done {
    var value = false
}

private actor Asked {
    var calls: [[DeviceID]] = []

    func add(_ ids: [DeviceID]) {
        calls.append(ids)
    }
}
