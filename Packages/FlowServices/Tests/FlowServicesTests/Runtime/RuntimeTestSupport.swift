// RuntimeTestSupport — an AppRuntime on SimulatedBackend + ManualClock + in-memory stores (ADR 0026 §6: "swift
// test runs it end to end").

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

/// A backend with no devices that counts wake-ups and reports health, standing in for `HomeKitAdapter`.
actor WakeCountingBackend: ResubscribingBackend, HealthReporting {
    nonisolated let id = "counter"
    nonisolated let events: AsyncStream<DeviceEvent>
    private(set) var resubscribes = 0

    init() {
        events = AsyncStream { _ in }
    }

    func connect() async throws {}

    func devices() async throws -> [Device] {
        []
    }

    func read(_ device: DeviceID, _: Capability) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }

    func write(_ device: DeviceID, _: Capability, _: JSONValue) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }

    func resubscribeAll() async {
        resubscribes += 1
    }

    func healthSnapshot() async -> HomeKitHealth {
        HomeKitHealth(state: .connected, authorization: .authorized, reachableCount: 7)
    }
}

/// A backend whose `connect()` sleeps on the manual clock until `connectAt`, like HomeKit's slow first connect.
actor SlowBackend: DeviceBackend {
    nonisolated let id = "slow"
    nonisolated let events: AsyncStream<DeviceEvent>
    private let clock: ManualClock
    private let connectAt: Date

    init(clock: ManualClock, connectAt: Date) {
        self.clock = clock
        self.connectAt = connectAt
        events = AsyncStream { _ in }
    }

    func connect() async throws {
        try await clock.sleep(until: connectAt)
    }

    func devices() async throws -> [Device] {
        []
    }

    func read(_ device: DeviceID, _: Capability) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }

    func write(_ device: DeviceID, _: Capability, _: JSONValue) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }
}

/// A `RunStore` whose every write throws, for the store-failure counter.
struct FailingRunStore: RunStore {
    struct Failure: Error {}

    func recordRunStarted(_: Run) async throws {
        throw Failure()
    }

    func recordRunFinished(_: Run) async throws {
        throw Failure()
    }

    func recordExecutionStarted(_: ActionExecution) async throws {
        throw Failure()
    }

    func recordExecutionFinished(_: ActionExecution) async throws {
        throw Failure()
    }
}

/// Collects `RuntimeEvent`s from the runtime's `onEvent` callback.
actor EventLog {
    private(set) var events: [RuntimeEvent] = []

    func append(_ event: RuntimeEvent) {
        events.append(event)
    }
}

struct RuntimeHarness {
    static let t0 = Date(timeIntervalSince1970: 1_790_769_600) // 2026-09-30T12:00:00Z
    static let climateID = DeviceID(
        backend: "homekit",
        accessory: "6C1E2A7B-4F3D-4C8A-9E21-000000000003",
        service: "0000008A-0000-1000-8000-0026BB765291"
    )

    let runtime: AppRuntime
    let clock: ManualClock
    let backend: SimulatedBackend
    let counter: WakeCountingBackend
    let secrets: InMemorySecretStore
    let channel: RecordingNotificationChannel
    let events: EventLog

    init(
        clock: ManualClock = ManualClock(now: t0),
        runStore: (@Sendable (AppDatabase) -> any RunStore)? = nil,
        extraBackends: [any DeviceBackend] = []
    ) throws {
        let backend = try SimulatedBackend(id: "homekit", snapshotData: Data(contentsOf: Self.fixture("devices.json")))
        let counter = WakeCountingBackend()
        let secrets = InMemorySecretStore()
        let channel = RecordingNotificationChannel()
        let events = EventLog()
        self.clock = clock
        self.backend = backend
        self.counter = counter
        self.secrets = secrets
        self.channel = channel
        self.events = events
        runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
            backends: [backend, counter] + extraBackends,
            clock: clock,
            notificationChannels: [channel],
            transport: ScriptedTransport(),
            secrets: { _ in secrets },
            runStore: runStore,
            onEvent: { event in Task { await events.append(event) } }
        )
    }

    /// Starts the runtime and waits until no backend is still `connecting` (connect runs off the start path).
    func start(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        await runtime.start()
        try await waitUntil("backends connected", sourceLocation: sourceLocation) {
            await !runtime.status.backendStates.values.contains(.connecting)
        }
    }

    /// `Fixtures/<name>` at the repository root.
    static func fixture(_ name: String) -> URL {
        var url = URL(filePath: #filePath)
        for _ in 0 ..< 6 {
            url.deleteLastPathComponent()
        }
        return url.appending(path: "Fixtures").appending(path: name)
    }

    /// Saves `flow` through the runtime's repository at the manual clock's time and applies it.
    @discardableResult
    func save(_ flow: Flow) async throws -> Flow {
        let repository = try #require(await runtime.flowRepository)
        let saved = try await repository.save(flow, at: clock.now)
        await runtime.apply(flow: saved)
        return saved
    }

    /// The Flow's runs, newest first.
    func runs(of flowID: FlowID) async throws -> [Run] {
        let repository = try #require(await runtime.runRepository)
        return try await repository.runs(flowID: flowID)
    }

    /// Polls `condition` every 5 ms of wall time until it holds or `testWaitLimit` passes.
    func waitUntil(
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

    /// Waits until the Flow has a finished run and returns it.
    func finishedRun(of flowID: FlowID, sourceLocation: SourceLocation = #_sourceLocation) async throws -> Run {
        try await waitUntil("a finished run", sourceLocation: sourceLocation) {
            try await runs(of: flowID).contains { $0.status != .running }
        }
        return try #require(try await runs(of: flowID).first { $0.status != .running })
    }

    /// Changes the climate sensor's temperature through the simulated backend.
    func setTemperature(_ value: Double, from previous: Double) async {
        await backend.simulate(.stateChanged(
            device: Self.climateID, capability: .temperature, value: .number(value), previous: .number(previous),
            at: Self.t0
        ))
    }

    /// A Flow with one trigger of `type` and `config` feeding a Transform that echoes the trigger.
    static func flow(_ slug: Slug, trigger type: ActionType, _ config: [String: JSONValue]) -> Flow {
        Flow(
            slug: slug,
            name: slug.rawValue,
            actions: [
                Action(slug: "start", type: type, name: "Start", config: config),
                Action(slug: "echo", type: .transform, name: "Echo", config: ["template": ["ok": true]]),
            ],
            edges: [Edge(from: "start", to: "echo")],
            returnAction: "echo"
        )
    }

    static func deviceTrigger() -> [String: JSONValue] {
        ["device_id": .string(climateID.rawValue), "capability": "temperature", "condition": "changed"]
    }
}
