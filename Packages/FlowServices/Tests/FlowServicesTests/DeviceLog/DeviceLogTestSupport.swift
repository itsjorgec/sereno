// DeviceLogTestSupport — a recorder over SimulatedBackend, an in-memory database and a ManualClock, plus a sink that
// fails on demand and a backend that connects silently (ADR 0030 §2–3).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

enum DeviceLogFixture {
    static let t0 = Date(timeIntervalSince1970: 1_790_769_600) // 2026-09-30T12:00:00Z
    static let lampID = DeviceID(backend: "sim", accessory: "A1", service: "S1")
    static let thermoID = DeviceID(backend: "sim", accessory: "A2", service: "S2")
    static let plugID = DeviceID(backend: "sim", accessory: "A3", service: "S3")

    static let lamp = Device(
        id: lampID, backend: "sim", name: "Den Lamp", room: "Den", type: .light,
        capabilities: [.onOff, .brightness], reachable: true, lastSeen: t0,
        state: ["on_off": false, "brightness": 40]
    )
    static let thermo = Device(
        id: thermoID, backend: "sim", name: "Hall Thermometer", room: "Hall", type: .sensor,
        capabilities: [.temperature], reachable: true, lastSeen: nil, state: ["temperature": 20]
    )
    static let plug = Device(
        id: plugID, backend: "sim", name: "Kettle Plug", room: nil, type: .outlet,
        capabilities: [.onOff], reachable: true, lastSeen: nil, state: ["on_off": false]
    )
}

/// A `DeviceLogSink` that forwards to a repository and makes the next `failures` appends throw.
actor FlakySink: DeviceLogSink {
    struct Failure: Error {}

    let base: DeviceLogRepository
    private var failures: Int

    init(base: DeviceLogRepository, failures: Int) {
        self.base = base
        self.failures = failures
    }

    func append(_ entries: [DeviceLogEntry]) async throws {
        if failures > 0 {
            failures -= 1
            throw Failure()
        }
        try await base.append(entries)
    }

    func upsertDevices(_ rows: [DeviceCacheRow]) async throws {
        try await base.upsertDevices(rows)
    }

    func markRemoved(_ id: String, at date: Date) async throws -> Bool {
        try await base.markRemoved(id, at: date)
    }

    func setReachable(_ id: String, reachable: Bool, at date: Date) async throws -> Bool {
        try await base.setReachable(id, reachable: reachable, at: date)
    }

    func devices(includingRemoved: Bool) async throws -> [DeviceCacheRow] {
        try await base.devices(includingRemoved: includingRemoved)
    }

    func latestStates(deviceIDs: [String]) async throws -> [String: [String: DeviceLogLatestState]] {
        try await base.latestStates(deviceIDs: deviceIDs)
    }
}

/// A backend whose `connect()` emits nothing, like HomeKit before its first enumeration; `announceConnected()`
/// emits `backendStateChanged(.connected)` later.
actor QuietBackend: DeviceBackend {
    nonisolated let id = "sim"
    nonisolated let events: AsyncStream<DeviceEvent>
    private let continuation: AsyncStream<DeviceEvent>.Continuation
    private let list: [Device]

    init(devices: [Device]) {
        list = devices
        (events, continuation) = AsyncStream.makeStream()
    }

    func connect() async throws {}

    func devices() async throws -> [Device] {
        list
    }

    func read(_ device: DeviceID, _: Capability) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }

    func write(_ device: DeviceID, _: Capability, _: JSONValue) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }

    func announceConnected() {
        continuation.yield(.backendStateChanged(backend: id, state: .connected))
    }

    func emit(_ event: DeviceEvent) {
        continuation.yield(event)
    }
}

/// A `DeviceLogSink` over a repository whose `latestStates` waits, once armed, until `release()`; `arrived` tells
/// the test the recorder is waiting there.
actor GatedSink: DeviceLogSink {
    let base: DeviceLogRepository
    private var armed = false
    private(set) var arrived = false
    private var waiter: CheckedContinuation<Void, Never>?

    init(base: DeviceLogRepository) {
        self.base = base
    }

    func arm() {
        armed = true
    }

    func release() {
        armed = false
        waiter?.resume()
        waiter = nil
    }

    func latestStates(deviceIDs: [String]) async throws -> [String: [String: DeviceLogLatestState]] {
        if armed {
            arrived = true
            await withCheckedContinuation { waiter = $0 }
        }
        return try await base.latestStates(deviceIDs: deviceIDs)
    }

    func append(_ entries: [DeviceLogEntry]) async throws {
        try await base.append(entries)
    }

    func upsertDevices(_ rows: [DeviceCacheRow]) async throws {
        try await base.upsertDevices(rows)
    }

    func markRemoved(_ id: String, at date: Date) async throws -> Bool {
        try await base.markRemoved(id, at: date)
    }

    func setReachable(_ id: String, reachable: Bool, at date: Date) async throws -> Bool {
        try await base.setReachable(id, reachable: reachable, at: date)
    }

    func devices(includingRemoved: Bool) async throws -> [DeviceCacheRow] {
        try await base.devices(includingRemoved: includingRemoved)
    }
}

struct RecorderHarness {
    let clock: ManualClock
    let hub: DeviceHub
    let backend: SimulatedBackend
    let database: AppDatabase
    let repository: DeviceLogRepository
    let recorder: DeviceEventRecorder

    /// A connected hub over the lamp and the thermometer; `settings` are stored before the recorder exists.
    static func make(
        settings: [String: JSONValue] = [:],
        failures: Int = 0,
        batchSize: Int = DeviceEventRecorder.defaultBatchSize
    ) async throws -> RecorderHarness {
        let clock = ManualClock(now: DeviceLogFixture.t0)
        let backend = SimulatedBackend(id: "sim", devices: [DeviceLogFixture.lamp, DeviceLogFixture.thermo])
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let database = try AppDatabase.inMemory()
        for (key, value) in settings {
            try await database.setSetting(key, to: value)
        }
        let repository = DeviceLogRepository(database: database)
        let sink: any DeviceLogSink = failures > 0 ? FlakySink(base: repository, failures: failures) : repository
        let recorder = DeviceEventRecorder(
            hub: hub, sink: sink, database: database, clock: clock, flushInterval: 1, batchSize: batchSize
        )
        return RecorderHarness(
            clock: clock, hub: hub, backend: backend, database: database, repository: repository, recorder: recorder
        )
    }

    func entries() async throws -> [DeviceLogEntry] {
        try await repository.entries(matching: DeviceLogQuery(limit: 10000)).reversed()
    }

    func waitForStats(
        _ what: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ condition: @escaping (DeviceEventRecorderStats) -> Bool
    ) async throws {
        try await waitFor(what, sourceLocation: sourceLocation) { await condition(recorder.stats()) }
    }

    func setTemperature(_ value: Double, from previous: Double) async {
        await backend.simulate(.stateChanged(
            device: DeviceLogFixture.thermoID, capability: .temperature, value: .number(value),
            previous: .number(previous), at: DeviceLogFixture.t0
        ))
    }
}

extension RuntimeHarness {
    /// ``start(sourceLocation:)``, then waits for the runtime's post-connect device refresh: the backends read as
    /// connected before it runs, and it ends with a flush that writes whatever the test has buffered by then.
    func startAndRefresh(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await start(sourceLocation: sourceLocation)
        try await waitUntil("the post-connect device refresh", sourceLocation: sourceLocation) {
            await (runtime.recorderStats()?.devicesRefreshed ?? 0) >= 1
        }
    }
}

/// Polls `condition` every 5 ms of wall time until it holds or `testWaitLimit` passes.
func waitFor(
    _ what: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () async throws -> Bool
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
