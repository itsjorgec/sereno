// DeviceLogCatchUpTests — the launch catch-up: the first reading of each device in a run is compared with the newest
// logged `state` row, so a change made while Sereno was not running gets one row (owner decision 2026-11-05).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("Device log catch-up after downtime")
struct DeviceLogCatchUpTests {
    typealias Fix = DeviceLogFixture

    static let earlier = Fix.t0.addingTimeInterval(-8 * 3600)
    static let remoteID = DeviceID(backend: "sim", accessory: "A4", service: "S4")
    static let remote = Device(
        id: remoteID, backend: "sim", name: "Hall Remote", room: "Hall", type: .button,
        capabilities: [.button, .battery], reachable: true, lastSeen: nil,
        state: ["button": "single_press", "battery": 80]
    )

    /// A recorder over a connected hub of `devices` and an in-memory database already holding `logged` and
    /// `settings`; not started.
    struct Launch {
        let clock: ManualClock
        let hub: DeviceHub
        let backend: SimulatedBackend
        let database: AppDatabase
        let repository: DeviceLogRepository
        let seeded: Int

        init(
            devices: [Device] = [Fix.lamp, Fix.thermo],
            logged: [DeviceLogEntry] = [],
            settings: [String: JSONValue] = [:]
        ) async throws {
            clock = ManualClock(now: Fix.t0)
            backend = SimulatedBackend(id: "sim", devices: devices)
            hub = DeviceHub()
            await hub.register(backend)
            await hub.connectAll()
            database = try AppDatabase.inMemory()
            for (key, value) in settings {
                try await database.setSetting(key, to: value)
            }
            repository = DeviceLogRepository(database: database)
            try await repository.append(logged)
            seeded = logged.count
        }

        func recorder() -> DeviceEventRecorder {
            DeviceEventRecorder(hub: hub, sink: repository, database: database, clock: clock, flushInterval: 1)
        }

        /// Rows written after the seeded ones, oldest first.
        func newRows() async throws -> [DeviceLogEntry] {
            let all: [DeviceLogEntry] = try await repository.entries(matching: DeviceLogQuery(limit: 10000)).reversed()
            return Array(all.dropFirst(seeded))
        }
    }

    static func state(_ device: DeviceID, _ capability: String, _ value: JSONValue) -> DeviceLogEntry {
        DeviceLogEntry(deviceID: device.rawValue, capability: capability, value: value, observedAt: earlier)
    }

    /// The lamp and thermometer as they were logged before the launch, every value equal to the current one.
    static let unchanged = [
        state(Fix.lampID, "on_off", false), state(Fix.lampID, "brightness", 40),
        state(Fix.thermoID, "temperature", 20),
    ]

    // MARK: - Launch

    @Test("a logged value equal to the current one writes nothing")
    func equalWritesNothing() async throws {
        let launch = try await Launch(logged: Self.unchanged)
        let recorder = launch.recorder()
        await recorder.start()
        await recorder.stop()
        #expect(try await launch.newRows().isEmpty)
    }

    @Test("a value that changed while Sereno was off gets one state row: current value, logged previous, now")
    func differentWritesOneRow() async throws {
        let logged = [Self.state(Fix.lampID, "on_off", true)] + Self.unchanged.dropFirst()
        let launch = try await Launch(logged: logged)
        let recorder = launch.recorder()
        await recorder.start()
        let rows = try await launch.newRows()
        #expect(rows.count == 1, "start() flushes the catch-up: \(rows)")
        let row = try #require(rows.first)
        #expect(row.kind == .state)
        #expect(row.deviceID == Fix.lampID.rawValue)
        #expect(row.capability == "on_off")
        #expect(row.value == .bool(false))
        #expect(row.previous == .bool(true))
        #expect(row.observedAt == Fix.t0)
        await recorder.stop()
        #expect(try await launch.newRows().count == 1)
    }

    @Test("no logged row for a capability: nothing, as before (the first reading is a baseline)")
    func noPriorRowUnchanged() async throws {
        let launch = try await Launch(logged: [Self.state(Fix.lampID, "on_off", false)])
        let recorder = launch.recorder()
        await recorder.start()
        await recorder.stop()
        #expect(try await launch.newRows().isEmpty, "brightness and temperature have no row and get none")
    }

    @Test("an empty log writes nothing at launch")
    func emptyLog() async throws {
        let launch = try await Launch()
        let recorder = launch.recorder()
        await recorder.start()
        await recorder.stop()
        #expect(try await launch.newRows().isEmpty)
    }

    @Test("numbers and booleans that round-trip through the log compare equal: 40 is 40.0, false is false, 21.3")
    func roundTripEquality() async throws {
        var thermo = Fix.thermo
        thermo.state = ["temperature": .number(21.3)]
        let logged = [
            Self.state(Fix.lampID, "on_off", .bool(false)),
            Self.state(Fix.lampID, "brightness", .number(40.0)),
            Self.state(Fix.thermoID, "temperature", .number(21.3)),
        ]
        let launch = try await Launch(devices: [Fix.lamp, thermo], logged: logged)
        let recorder = launch.recorder()
        await recorder.start()
        await recorder.stop()
        #expect(try await launch.newRows().isEmpty, "launch must not write a row for every capability")
    }

    @Test("an excluded capability is never compared")
    func excludedCapability() async throws {
        let logged = [Self.state(Fix.lampID, "on_off", true), Self.state(Fix.lampID, "brightness", 90)]
        let launch = try await Launch(
            logged: logged, settings: [SettingsKey.deviceLogExcludedCapabilities: ["on_off"]]
        )
        let recorder = launch.recorder()
        await recorder.start()
        await recorder.stop()
        let rows = try await launch.newRows()
        #expect(rows.map(\.capability) == ["brightness"])
        #expect(rows.first?.value == .number(40))
    }

    @Test("with the log off nothing is written")
    func logOff() async throws {
        let launch = try await Launch(
            logged: [Self.state(Fix.lampID, "on_off", true)], settings: [SettingsKey.deviceLogEnabled: false]
        )
        let recorder = launch.recorder()
        await recorder.start()
        await recorder.stop()
        #expect(try await launch.newRows().isEmpty)
    }

    @Test("a button is never part of the comparison; its sibling state still is")
    func buttonNeverCompared() async throws {
        let logged = [Self.state(Self.remoteID, "button", "double_press"), Self.state(Self.remoteID, "battery", 95)]
        let launch = try await Launch(devices: [Self.remote], logged: logged)
        let recorder = launch.recorder()
        await recorder.start()
        await recorder.stop()
        let rows = try await launch.newRows()
        #expect(rows.map(\.capability) == ["battery"])
    }

    @Test("a second launch with nothing changed writes nothing")
    func idempotent() async throws {
        let launch = try await Launch(logged: [Self.state(Fix.lampID, "on_off", true)])
        let first = launch.recorder()
        await first.start()
        await first.stop()
        #expect(try await launch.newRows().count == 1)

        let second = launch.recorder()
        await second.start()
        await second.stop()
        #expect(try await launch.newRows().count == 1)
    }

    @Test("a reloaded home re-announcing a device does not compare it twice in one run")
    func oncePerRun() async throws {
        let launch = try await Launch(logged: [Self.state(Fix.lampID, "on_off", true)])
        let recorder = launch.recorder()
        await recorder.start()
        await recorder.refreshDevices()
        await launch.backend.simulate(.deviceAdded(Fix.lamp))
        await recorder.stop()
        #expect(try await launch.newRows().count == 1)
    }

    // MARK: - Reachability and late devices

    @Test("a device unreachable at launch gets no catch-up row when it comes back; its first live change is logged")
    func unreachableThenReachable() async throws {
        var lamp = Fix.lamp
        lamp.reachable = false
        let launch = try await Launch(devices: [lamp, Fix.thermo], logged: [Self.state(Fix.lampID, "on_off", true)])
        let recorder = launch.recorder()
        await recorder.start()
        #expect(try await launch.newRows().isEmpty, "an unreachable device's values are not current")

        // HomeKit only re-subscribes when a device comes back: the value it holds is its cache, not a reading.
        await launch.backend.setReachable(Fix.lampID, true)
        try await waitFor("the reachability row") {
            await launch.clock.advance(by: 1)
            return try await launch.newRows().contains { $0.kind == .reachability }
        }
        await launch.clock.advance(by: 1)
        #expect(try await launch.newRows().contains { $0.kind == .state } == false, "no row from a cached value")

        let changedAt = Fix.t0.addingTimeInterval(30)
        await launch.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .onOff, value: true, previous: false, at: changedAt
        ))
        try await waitFor("the live row") {
            await launch.clock.advance(by: 1)
            return try await launch.newRows().contains { $0.kind == .state }
        }
        await recorder.stop()
        let states = try await launch.newRows().filter { $0.kind == .state }
        #expect(states.count == 1, "\(states)")
        #expect(states.first?.value == .bool(true))
        #expect(states.first?.observedAt == changedAt)
    }

    @Test("a device first seen unreachable is not compared when a home reload re-announces it reachable")
    func unreachableThenReannounced() async throws {
        var lamp = Fix.lamp
        lamp.reachable = false
        let launch = try await Launch(devices: [lamp], logged: [Self.state(Fix.lampID, "on_off", true)])
        let recorder = launch.recorder()
        await recorder.start()
        await launch.backend.simulate(.deviceAdded(Fix.lamp))
        try await waitFor("the cache shows the lamp reachable") {
            await launch.clock.advance(by: 1)
            return try await launch.repository.devices().first { $0.id == Fix.lampID.rawValue }?.reachable == true
        }
        await launch.clock.advance(by: 1)
        await recorder.stop()
        #expect(try await launch.newRows().contains { $0.kind == .state } == false)
    }

    @Test("excluding the capability or switching the log off before a late device joins writes nothing afterwards")
    func settingsChangedMidway() async throws {
        let settings = MutableSettings(enabled: true, excluded: [])
        for change in [MutableSettings.Change.exclude("on_off"), .switchOff] {
            let launch = try await Launch(logged: [Self.state(Fix.plugID, "on_off", true)])
            await settings.reset()
            let recorder = DeviceEventRecorder(
                hub: launch.hub, sink: launch.repository, database: launch.database, clock: launch.clock,
                flushInterval: 1, settings: settings
            )
            await recorder.start()
            await settings.apply(change)
            await recorder.reloadSettings()
            await launch.backend.simulate(.deviceAdded(Fix.plug))
            // The flush that caches the plug ran the catch-up for it first.
            try await waitFor("the cache holds the plug (\(change))") {
                await launch.clock.advance(by: 1)
                return try await launch.repository.devices().contains { $0.id == Fix.plugID.rawValue }
            }
            await recorder.stop()
            #expect(try await launch.newRows().contains { $0.kind == .state } == false, "\(change)")
        }
    }

    @Test("a device added later in the run is compared when it joins")
    func addedLater() async throws {
        let launch = try await Launch(logged: [Self.state(Fix.plugID, "on_off", true)])
        let recorder = launch.recorder()
        await recorder.start()
        await launch.backend.simulate(.deviceAdded(Fix.plug))
        try await waitFor("the plug's catch-up row") {
            await launch.clock.advance(by: 1)
            return try await launch.newRows().contains { $0.kind == .state }
        }
        await recorder.stop()
        let state = try #require(try await launch.newRows().first { $0.kind == .state })
        #expect(state.deviceID == Fix.plugID.rawValue)
        #expect(state.value == .bool(false))
        #expect(state.previous == .bool(true))
    }

    @Test("a live row still buffered when the comparison runs wins: no catch-up row for that capability")
    func liveChangeFirst() async throws {
        let launch = try await Launch(
            devices: [Fix.thermo], logged: [Self.state(Fix.lampID, "brightness", 10)]
        )
        let recorder = launch.recorder()
        await recorder.start()
        await launch.backend.simulate(.deviceAdded(Fix.lamp))
        await launch.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .brightness, value: 70, previous: 40, at: Fix.t0
        ))
        try await waitFor("the added and live rows are buffered") { await recorder.stats().buffered == 2 }
        await launch.clock.advance(by: 1)
        await recorder.stop()
        let states = try await launch.newRows().filter { $0.kind == .state }
        #expect(states.count == 1, "only the live row: \(states)")
        #expect(states.first?.value == .number(70))
        #expect(states.first?.observedAt == Fix.t0)
    }

    @Test("a live change queued behind the connect that ran the catch-up is not logged twice; a later one is")
    func noDoubleRowBehindConnect() async throws {
        let clock = ManualClock(now: Fix.t0)
        let backend = QuietBackend(devices: [Fix.lamp])
        let hub = DeviceHub()
        await hub.register(backend)
        let database = try AppDatabase.inMemory()
        let repository = DeviceLogRepository(database: database)
        try await repository.append([Self.state(Fix.lampID, "on_off", false)])
        let sink = GatedSink(base: repository)
        let recorder = DeviceEventRecorder(hub: hub, sink: sink, database: database, clock: clock, flushInterval: 1)
        await recorder.start()
        await hub.connectAll()
        await sink.arm()
        // The post-connect refresh first sees the lamp and its catch-up waits on the store read...
        await backend.announceConnected()
        try await waitFor("the catch-up waits on the store") { await sink.arrived }
        // ...while a change reaches the hub; its event waits behind the connect in the recorder's queue.
        await backend.emit(.stateChanged(
            device: Fix.lampID,
            capability: .onOff,
            value: true,
            previous: false,
            at: Fix.t0
        ))
        try await waitFor("the hub holds the change") { await hub.device(Fix.lampID)?.value(of: .onOff) == .bool(true) }
        await sink.release()
        let states = { try await repository.entries(matching: DeviceLogQuery(kinds: [.state])).reversed().dropFirst() }
        try await waitFor("the catch-up row") {
            await clock.advance(by: 1)
            return try await !states().isEmpty
        }
        for _ in 0 ..< 3 {
            await clock.advance(by: 1)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await states().map(\.value) == [.bool(true)], "one row for one change")

        // A real change afterwards is logged as usual.
        let later = await clock.now
        await backend.emit(.stateChanged(
            device: Fix.lampID,
            capability: .onOff,
            value: false,
            previous: true,
            at: later
        ))
        try await waitFor("the later live row") {
            await clock.advance(by: 1)
            return try await states().count == 2
        }
        await recorder.stop()
        #expect(try await states().map(\.value) == [.bool(true), .bool(false)])
    }
}

// MARK: - Turning the log on, or a capability back on, mid-run

extension DeviceLogCatchUpTests {
    /// A launch whose recorder reads `settings`, started, with the lamp's and thermometer's values logged as they
    /// are now.
    static func started(_ settings: MutableSettings) async throws -> (Launch, DeviceEventRecorder) {
        let launch = try await Launch(logged: unchanged)
        let recorder = DeviceEventRecorder(
            hub: launch.hub, sink: launch.repository, database: launch.database, clock: launch.clock,
            flushInterval: 1, settings: settings
        )
        await recorder.start()
        return (launch, recorder)
    }

    /// The lamp's brightness changes live, and the hub holds the new value.
    static func dim(_ launch: Launch, to value: Double, from previous: Double) async throws {
        await launch.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .brightness, value: .number(value), previous: .number(previous),
            at: Fix.t0
        ))
        try await waitFor("the hub holds brightness \(value)") {
            await launch.hub.device(Fix.lampID)?.value(of: .brightness) == .number(value)
        }
    }

    /// Flushes until a `state` row exists (or a bounded wait records an issue), then a few more ticks.
    static func flushRows(_ launch: Launch, expecting: Bool) async throws {
        if expecting {
            try await waitFor("a state row") {
                await launch.clock.advance(by: 1)
                return try await launch.newRows().contains { $0.kind == .state }
            }
        }
        for _ in 0 ..< 3 {
            await launch.clock.advance(by: 1)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test("log off at launch, a change while off, log turned on: the change gets one catch-up row")
    func changeWhileOffAtLaunch() async throws {
        let settings = MutableSettings(enabled: false, excluded: [])
        let (launch, recorder) = try await Self.started(settings)
        try await Self.dim(launch, to: 70, from: 40)
        await settings.set(enabled: true)
        await recorder.reloadSettings()
        try await Self.flushRows(launch, expecting: true)
        await recorder.stop()
        let states = try await launch.newRows().filter { $0.kind == .state }
        #expect(states.count == 1, "\(states)")
        #expect(states.first?.capability == "brightness")
        #expect(states.first?.value == .number(70))
        #expect(states.first?.previous == .number(40))
    }

    @Test("a device compared before the log went off is compared again when it comes back on, once")
    func changeWhileOffAfterCompare() async throws {
        let settings = MutableSettings(enabled: true, excluded: [])
        let (launch, recorder) = try await Self.started(settings)
        #expect(try await launch.newRows().isEmpty, "compared at launch: nothing differs")
        await settings.set(enabled: false)
        await recorder.reloadSettings()
        try await Self.dim(launch, to: 70, from: 40)
        await settings.set(enabled: true)
        await recorder.reloadSettings()
        try await Self.flushRows(launch, expecting: true)

        // Off and on again with nothing changed: no second row.
        await settings.set(enabled: false)
        await recorder.reloadSettings()
        await settings.set(enabled: true)
        await recorder.reloadSettings()
        try await Self.flushRows(launch, expecting: false)
        await recorder.stop()
        let states = try await launch.newRows().filter { $0.kind == .state }
        #expect(states.count == 1, "\(states)")
        #expect(states.first?.value == .number(70))
    }

    @Test("a change to an excluded capability is caught up when the capability is included again")
    func changeWhileExcluded() async throws {
        let settings = MutableSettings(enabled: true, excluded: ["brightness"])
        let (launch, recorder) = try await Self.started(settings)
        try await Self.dim(launch, to: 70, from: 40)
        await settings.set(excluded: [])
        await recorder.reloadSettings()
        try await Self.flushRows(launch, expecting: true)
        await recorder.stop()
        let states = try await launch.newRows().filter { $0.kind == .state }
        #expect(states.map(\.capability) == ["brightness"], "\(states)")
        #expect(states.first?.value == .number(70))
    }

    @Test("turning the log on does not compare a device that came back from unreachable: its values are a cache")
    func turnOnSkipsCachedValues() async throws {
        let settings = MutableSettings(enabled: false, excluded: [])
        let (launch, recorder) = try await Self.started(settings)
        try await Self.dim(launch, to: 70, from: 40)
        await launch.backend.setReachable(Fix.lampID, false)
        await launch.backend.setReachable(Fix.lampID, true)
        await launch.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .onOff, value: true, previous: false, at: Fix.t0
        ))
        try await waitFor("the hub holds on_off true") {
            await launch.hub.device(Fix.lampID)?.value(of: .onOff) == .bool(true)
        }
        await settings.set(enabled: true)
        await recorder.reloadSettings()
        try await Self.flushRows(launch, expecting: true)
        await recorder.stop()
        let states = try await launch.newRows().filter { $0.kind == .state }
        #expect(states.map(\.capability) == ["on_off"], "only the value notified since it came back: \(states)")
    }
}

/// Settings the test changes between `start()` and a device's first report.
actor MutableSettings: DeviceLogSettingsSource {
    enum Change: Sendable, Equatable, CustomStringConvertible {
        case exclude(String)
        case switchOff

        var description: String {
            switch self {
            case let .exclude(slug): "exclude \(slug)"
            case .switchOff: "switch off"
            }
        }
    }

    private var enabled: Bool
    private var excluded: [String]

    init(enabled: Bool, excluded: [String]) {
        self.enabled = enabled
        self.excluded = excluded
    }

    func reset() {
        enabled = true
        excluded = []
    }

    func set(enabled: Bool) {
        self.enabled = enabled
    }

    func set(excluded: [String]) {
        self.excluded = excluded
    }

    func apply(_ change: Change) {
        switch change {
        case let .exclude(slug): excluded.append(slug)
        case .switchOff: enabled = false
        }
    }

    func read() async throws -> (enabled: Bool, excluded: [String]) {
        (enabled, excluded)
    }
}

/// The catch-up inside a real runtime: a log row only, never a Flow run; "Changed … ago" reads its time.
@Suite("Device log catch-up in the runtime")
struct DeviceLogCatchUpRuntimeTests {
    @Test("a catch-up row starts zero Flow runs, and lastChanges returns the catch-up time")
    func zeroRunsAndLastChange() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sereno-catchup-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "sereno.sqlite")
        let now = RuntimeHarness.t0
        let climate = RuntimeHarness.climateID
        let flow = RuntimeHarness.flow("warmth", trigger: .deviceEvent, RuntimeHarness.deviceTrigger())
        do {
            // Before this launch: the sensor last logged 19 °C and a Flow fires on every temperature change.
            let seed = try AppDatabase.open(at: url)
            try await DeviceLogRepository(database: seed).append([DeviceLogEntry(
                deviceID: climate.rawValue, capability: "temperature", value: 19,
                observedAt: now.addingTimeInterval(-8 * 3600)
            )])
            try await FlowRepository(database: seed).save(flow, at: now.addingTimeInterval(-9 * 3600))
        }
        let backend = try SimulatedBackend(
            id: "homekit", snapshotData: Data(contentsOf: RuntimeHarness.fixture("devices.json"))
        )
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(databaseURL: url, webhook: WebhookServerConfiguration(port: 0)),
            backends: [backend],
            clock: ManualClock(now: now),
            notificationChannels: [],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        #expect(await runtime.status.registeredTriggers == ["device_event": 1])
        let deviceLog = try #require(await runtime.deviceLog)
        let runs = try #require(await runtime.runRepository)

        try await waitFor("the catch-up row for the sensor (21.3 °C now)") {
            try await deviceLog.entries(matching: DeviceLogQuery(deviceID: climate.rawValue, kinds: [.state]))
                .count == 2
        }
        let row = try #require(try await deviceLog.latest(deviceID: climate.rawValue, capability: "temperature"))
        #expect(row.value == .number(21.3))
        #expect(row.previous == .number(19))
        #expect(row.observedAt == now)
        let changes = try #require(try await runtime.lastChanges(for: climate))
        #expect(changes.lastChange(of: .temperature) == .changed(at: now))
        #expect(try await runs.runs(flowID: flow.id).isEmpty, "a catch-up row is not a device event")

        // The trigger is live: a real change afterwards starts exactly one run, the first one.
        await backend.simulate(.stateChanged(
            device: climate, capability: .temperature, value: 22, previous: 21.3, at: now
        ))
        try await waitFor("the live change's run") { try await !runs.runs(flowID: flow.id).isEmpty }
        #expect(try await runs.runs(flowID: flow.id).count == 1)
        await runtime.stop()
    }
}
