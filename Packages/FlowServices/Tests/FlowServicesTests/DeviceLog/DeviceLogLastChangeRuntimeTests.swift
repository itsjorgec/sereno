// DeviceLogLastChangeRuntimeTests — the runtime accessors behind "Changed … ago" (D-85) and "changed when" (D-90),
// and "Leave out of the device event log" through the global exclusion setting, on SimulatedBackend and an
// in-memory database. Self-contained: no shared test-support helpers.

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("AppRuntime last change per capability")
struct DeviceLogLastChangeRuntimeTests {
    static let t0 = Date(timeIntervalSince1970: 1_790_769_600) // 2026-09-30T12:00:00Z
    static let lampID = DeviceID(backend: "sim", accessory: "L1", service: "S1")
    static let plugID = DeviceID(backend: "sim", accessory: "P1", service: "S1")
    static let fanID = DeviceID(backend: "sim", accessory: "F1", service: "S1")

    static let lamp = Device(
        id: lampID, backend: "sim", name: "Desk Lamp", room: "Office", type: .light,
        capabilities: [.onOff, .brightness], reachable: true, lastSeen: t0, state: ["on_off": false, "brightness": 40]
    )
    static let plug = Device(
        id: plugID, backend: "sim", name: "Kettle Plug", room: "Kitchen", type: .outlet,
        capabilities: [.onOff], reachable: true, lastSeen: t0, state: ["on_off": false]
    )

    struct Harness {
        let runtime: AppRuntime
        let backend: SimulatedBackend

        init() {
            backend = SimulatedBackend(
                id: "sim",
                devices: [DeviceLogLastChangeRuntimeTests.lamp, DeviceLogLastChangeRuntimeTests.plug]
            )
            runtime = AppRuntime(
                configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
                backends: [backend],
                clock: ManualClock(now: DeviceLogLastChangeRuntimeTests.t0),
                notificationChannels: [],
                transport: ScriptedTransport(),
                secrets: { _ in InMemorySecretStore() }
            )
        }

        /// Returns once the runtime's post-connect device refresh is done: it reads as connected before that
        /// refresh runs, and the refresh ends with a flush that would write rows a test means to keep buffered.
        func start() async throws {
            await runtime.start()
            try await eventually("the backend connected and the post-connect refresh done") {
                let connected = await !runtime.status.backendStates.values.contains(.connecting)
                let refreshed = await (runtime.recorderStats()?.devicesRefreshed ?? 0) >= 1
                return connected && refreshed
            }
        }

        func change(_ device: DeviceID, _ capability: Capability, to value: JSONValue) async {
            await backend.simulate(.stateChanged(
                device: device, capability: capability, value: value, previous: nil,
                at: DeviceLogLastChangeRuntimeTests.t0
            ))
        }
    }

    /// Polls every 5 ms of wall time, for at most `testWaitLimit`, then records an issue instead of hanging.
    static func eventually(
        _ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + testWaitLimit
        while ContinuousClock.now < deadline {
            if try await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting for \(what)", sourceLocation: sourceLocation)
    }

    static func at(_ seconds: Double) -> Date {
        StoreTimestamp.normalized(t0.addingTimeInterval(seconds))
    }

    static func entry(
        _ device: DeviceID,
        _ capability: String,
        _ value: JSONValue,
        at seconds: Double
    ) -> DeviceLogEntry {
        DeviceLogEntry(deviceID: device.rawValue, capability: capability, value: value, observedAt: at(seconds))
    }

    @Test("a stopped runtime has no last changes, no recording state, and refuses to change an exclusion")
    func stopped() async throws {
        let harness = Harness()
        #expect(try await harness.runtime.lastChanges(for: Self.lampID) == nil)
        #expect(try await harness.runtime.lastChanges(for: [Self.lampID]) == nil)
        #expect(await harness.runtime.deviceLogRecording() == nil)
        #expect(await harness.runtime.isDeviceLogEnabled() == false)
        #expect(await harness.runtime.isCapabilityExcluded(.onOff) == false)
        await #expect(throws: AppRuntimeError.notRunning) {
            try await harness.runtime.setCapabilityExcluded(.onOff, excluded: true)
        }
    }

    @Test("with the log on: changed per capability, no change recorded where the log holds none, per device")
    func lastChangesPerDevice() async throws {
        let harness = Harness()
        try await harness.start()
        let log = try #require(await harness.runtime.deviceLog)
        try await log.append([
            Self.entry(Self.lampID, "on_off", true, at: 1),
            Self.entry(Self.plugID, "on_off", true, at: 2),
            Self.entry(Self.lampID, "on_off", false, at: 3),
            DeviceLogEntry(
                deviceID: Self.plugID.rawValue, capability: "reachable", value: false, kind: .reachability,
                observedAt: Self.at(4)
            ),
        ])
        #expect(await harness.runtime.isDeviceLogEnabled())
        let lamp = try #require(try await harness.runtime.lastChanges(for: Self.lampID))
        #expect(lamp.deviceID == Self.lampID)
        #expect(lamp.lastChange(of: .onOff) == .changed(at: Self.at(3)))
        #expect(lamp.lastChange(of: .brightness) == .noChangeRecorded)

        let all = try #require(try await harness.runtime.lastChanges(for: [Self.lampID, Self.plugID, Self.fanID]))
        #expect(Set(all.keys) == [Self.lampID, Self.plugID, Self.fanID])
        #expect(all[Self.plugID]?.lastChange(of: .onOff) == .changed(at: Self.at(2)))
        #expect(all[Self.plugID]?.changedAt.keys.sorted() == ["on_off"])
        #expect(all[Self.fanID]?.changedAt.isEmpty == true)
        #expect(all[Self.lampID] == lamp)
        await harness.runtime.stop()
    }

    @Test("with the log off the accessors return nil, so the line is omitted")
    func logDisabled() async throws {
        let harness = Harness()
        try await harness.start()
        let log = try #require(await harness.runtime.deviceLog)
        try await log.append([Self.entry(Self.lampID, "on_off", true, at: 1)])
        try await harness.runtime.setSetting(SettingsKey.deviceLogEnabled, to: false)
        await harness.runtime.deviceLogSettingsChanged()
        #expect(await harness.runtime.isDeviceLogEnabled() == false)
        #expect(await harness.runtime.deviceLogRecording()?.enabled == false)
        #expect(try await harness.runtime.lastChanges(for: Self.lampID) == nil)
        #expect(try await harness.runtime.lastChanges(for: [Self.lampID, Self.plugID]) == nil)
        await harness.runtime.stop()
    }

    @Test("leaving a capability out applies to every device at once, reads as not recorded, and can be undone")
    func exclusion() async throws {
        let harness = Harness()
        try await harness.start()
        let runtime = harness.runtime
        let log = try #require(await runtime.deviceLog)
        // The lamp's current values, so the launch catch-up has nothing to add whenever it runs.
        try await log.append([
            Self.entry(Self.lampID, "on_off", false, at: 1),
            Self.entry(Self.lampID, "brightness", 40, at: 2),
        ])

        try await runtime.setCapabilityExcluded(.onOff, excluded: true)
        #expect(await runtime.isCapabilityExcluded(.onOff))
        #expect(await runtime.isCapabilityExcluded(.brightness) == false)
        #expect(await runtime.deviceLogRecording()?.records(.onOff) == false)
        #expect(try await runtime.setting(SettingsKey.deviceLogExcludedCapabilities) == ["on_off"])
        let lamp = try #require(try await runtime.lastChanges(for: Self.lampID))
        #expect(lamp.lastChange(of: .onOff) == .notRecorded)
        #expect(lamp.changedAt["on_off"] == nil)
        #expect(lamp.lastChange(of: .brightness) == .changed(at: Self.at(2)))
        let plug = try #require(try await runtime.lastChanges(for: [Self.plugID])?[Self.plugID])
        #expect(plug.lastChange(of: .onOff) == .notRecorded)

        // The recorder skips the capability from the next event on, for every device; others still record.
        await harness.change(Self.plugID, .onOff, to: true)
        await harness.change(Self.lampID, .brightness, to: 70)
        try await Self.eventually("the brightness row buffered") {
            await runtime.recorderStats()?.buffered == 1
        }

        try await runtime.setCapabilityExcluded(.onOff, excluded: false)
        #expect(await runtime.isCapabilityExcluded(.onOff) == false)
        #expect(try await runtime.setting(SettingsKey.deviceLogExcludedCapabilities) == [])
        await harness.change(Self.plugID, .onOff, to: false)
        try await Self.eventually("the on_off row buffered") {
            await runtime.recorderStats()?.buffered == 2
        }
        await runtime.stop()
        let rows = try await log.entries().filter { $0.observedAt == Self.t0 }
        #expect(rows.map(\.capability).sorted() == ["brightness", "on_off"])
        #expect(rows.first { $0.capability == "on_off" }?.value == false)
    }

    @Test("rows already buffered for a capability that is then left out are not written")
    func bufferedRowsDroppedOnExclusion() async throws {
        let harness = Harness()
        try await harness.start()
        let runtime = harness.runtime
        await harness.change(Self.lampID, .brightness, to: 80)
        await harness.change(Self.lampID, .onOff, to: true)
        try await Self.eventually("two rows buffered") {
            await runtime.recorderStats()?.buffered == 2
        }
        try await runtime.setCapabilityExcluded(.brightness, excluded: true)
        #expect(await runtime.recorderStats()?.buffered == 1)
        let log = try #require(await runtime.deviceLog)
        await runtime.stop()
        #expect(try await log.entries().map(\.capability) == ["on_off"])
    }
}
