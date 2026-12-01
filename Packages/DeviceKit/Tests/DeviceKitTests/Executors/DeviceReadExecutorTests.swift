// DeviceReadExecutorTests — Device Action `mode: "get"` (ADR 0033 §2–§3, owner's failure policy of 2026-11-05)
// on DeviceHub + SimulatedBackend (behind a counting wrapper) + ManualClock. Nothing waits on the wall clock
// except the bounded polls, which fail with a message instead of hanging.

import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// The fixture `SimulatedBackend` behind a wrapper that counts reads and writes and can make a device's read hang
/// (ignoring cancellation, like a backend whose read cannot be cancelled) until ``release()``.
actor CountingBackend: DeviceBackend {
    nonisolated let id: String
    /// The wrapped fixture backend, for `simulate(_:)`.
    nonisolated let inner: SimulatedBackend
    private let hanging: Set<DeviceID>
    private var parked: [CheckedContinuation<Void, Never>] = []
    private(set) var reads = 0
    private(set) var writes = 0
    private(set) var hungReads = 0

    init(_ inner: SimulatedBackend, hanging: Set<DeviceID> = []) {
        id = inner.id
        self.inner = inner
        self.hanging = hanging
    }

    func connect() async throws {
        try await inner.connect()
    }

    func devices() async throws -> [Device] {
        try await inner.devices()
    }

    func read(_ device: DeviceID, _ cap: Capability) async throws -> JSONValue {
        reads += 1
        if hanging.contains(device) {
            hungReads += 1
            await withCheckedContinuation { parked.append($0) }
        }
        return try await inner.read(device, cap)
    }

    func write(_ device: DeviceID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue {
        writes += 1
        return try await inner.write(device, cap, value)
    }

    nonisolated var events: AsyncStream<DeviceEvent> {
        inner.events
    }

    /// Lets every hung read finish.
    func release() {
        for continuation in parked {
            continuation.resume()
        }
        parked.removeAll()
    }
}

/// Polls `condition` until it holds; records an issue naming `what` after `testWaitLimit`.
func eventually(
    _ what: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () async -> Bool
) async {
    let start = ContinuousClock.now
    while await !condition() {
        if Task.isCancelled || ContinuousClock.now - start >= testWaitLimit {
            Issue.record("Gave up after \(testWaitLimit) waiting for \(what)", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(1))
    }
}

@Suite("DeviceActionExecutor get", .timeLimit(.minutes(1)))
struct DeviceReadExecutorTests {
    typealias Fix = ExecutorFixture

    static let climateID = Fix.fixtureID("000000000003", "0000008A")
    static let officeID = Fix.fixtureID("000000000011", "0000008D")
    static let t0Text = "2026-09-30T12:00:00Z"

    /// A connected hub over the fixture devices behind a ``CountingBackend``.
    static func hub(hanging: Set<DeviceID> = []) async throws -> (DeviceHub, CountingBackend) {
        let simulated = try SimulatedBackend(id: "homekit", snapshotData: SimulatedBackendTests.loadFixtureData())
        let backend = CountingBackend(simulated, hanging: hanging)
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        return (hub, backend)
    }

    static func get(_ devices: [String: JSONValue], _ capability: String) -> [String: JSONValue] {
        devices.merging(["mode": "get", "capability": .string(capability)]) { $1 }
    }

    static func single(_ id: DeviceID, _ capability: String) -> [String: JSONValue] {
        get(["device_id": .string(id.rawValue)], capability)
    }

    static func list(_ ids: [DeviceID], _ capability: String) -> [String: JSONValue] {
        get(["device_ids": .array(ids.map { .string($0.rawValue) })], capability)
    }

    static func summary(_ id: DeviceID, _ name: String, _ room: String, _ type: String) -> JSONValue {
        ["id": .string(id.rawValue), "name": .string(name), "home": .null, "room": .string(room), "type": .string(type)]
    }

    static func expectError(
        _ code: String,
        _ executor: DeviceActionExecutor,
        _ config: [String: JSONValue],
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await DeviceActionExecutorTests.expectError(code, executor, config, sourceLocation: sourceLocation)
    }

    // MARK: - Single form

    @Test("single form emits the reading itself, shaped like the Device Event trigger's event")
    func singleSuccess() async throws {
        let (hub, backend) = try await Self.hub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let result = try await executor.execute(Fix.input(Self.single(Self.climateID, "humidity")))
        #expect(result.port == .default)
        #expect(result.output == [
            "device": Self.summary(Self.climateID, "Living Room Climate", "Living Room", "sensor"),
            "capability": "humidity",
            "capability_name": "Humidity",
            "value": 48,
            "value_text": .string(CapabilityValueFormatter.text(48, for: .humidity)),
            "previous_value": 48,
            "observed_at": .string(Self.t0Text),
            "error": .null,
        ])
        #expect(await backend.reads == 1)
        #expect(await backend.writes == 0)
    }

    @Test("previous_value is the hub's last known value before the read")
    func previousValue() async throws {
        let (hub, backend) = try await Self.hub()
        let simulated = backend.inner
        await simulated.simulate(.stateChanged(
            device: Self.climateID, capability: .humidity, value: 52, previous: 48, at: Fix.t0
        ))
        await eventually("the hub to record humidity 52") { await hub.lastKnownValue(Self.climateID, .humidity) == 52 }
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let output = try await executor.execute(Fix.input(Self.single(Self.climateID, "humidity"))).output
        #expect(output["value"] == 52)
        #expect(output["previous_value"] == 52)
        #expect(await hub.lastKnownValue(Self.climateID, .humidity) == 52)
    }

    @Test("single form: an unreachable device fails the action with device_unreachable")
    func singleUnreachable() async throws {
        let (hub, backend) = try await Self.hub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        await Self.expectError("device_unreachable", executor, Self.single(Fix.humidifierID, "humidity"))
        #expect(await backend.writes == 0)
    }

    @Test("single form: a read past readTimeout fails with timeout, without waiting for the read")
    func singleTimeout() async throws {
        let (hub, backend) = try await Self.hub(hanging: [Self.climateID])
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock, readTimeout: 2)
        let task = Task { try await executor.execute(Fix.input(Self.single(Self.climateID, "humidity"))) }
        await eventually("the read to start") { await backend.hungReads == 1 }
        await waitForSleeper(on: clock, deadline: Fix.t0.addingTimeInterval(2))
        await clock.advance(by: 2)
        do {
            _ = try await value(of: task, "the timed-out get")
            Issue.record("Expected timeout")
        } catch let error as ActionError {
            #expect(error.code == ActionError.RunnerCode.timeout)
            #expect(error.message.contains("did not answer"))
        }
        // The read is still parked: the action ended without it. Let it finish so nothing is left behind.
        #expect(await backend.hungReads == 1)
        await backend.release()
    }

    // MARK: - on_error through the runner

    static func runFlow(_ onError: String, _ executor: DeviceActionExecutor, clock: ManualClock) async throws
        -> (RunOutcome, [ActionExecution])
    {
        var config = Self.single(Fix.humidifierID, "humidity")
        config["on_error"] = .string(onError)
        let trigger = Action(slug: "hook", type: .webhook, name: "Hook", config: ["path": "read"])
        let read = Action(slug: "read", type: .deviceAction, name: "Read", config: config)
        let flow = Flow(
            slug: "reader",
            name: "Reader",
            actions: [trigger, read],
            edges: [Edge(from: "hook", to: "read")]
        )
        var executors = ActionExecutors()
        executors.register(executor, for: .deviceAction)
        let store = InMemoryRunStore()
        let coordinator = RunCoordinator(
            flows: InMemoryFlowProvider([flow]),
            executors: executors,
            store: store,
            environment: NoEnvironment(),
            clock: clock
        )
        let task = Task { try await coordinator.run(flow: flow, trigger: trigger, event: [:]) }
        let outcome = try await value(of: task, "the run")
        return await (outcome, store.executions(of: outcome.run.id))
    }

    struct NoEnvironment: RunEnvironment {
        func environment(at _: Date) async -> JSONValue {
            [:]
        }

        func credentialNames() async -> [String] {
            []
        }
    }

    @Test("single form honours on_error: stop fails the run, continue carries on, as a failed set does")
    func singleOnError() async throws {
        let clock = ManualClock(now: Fix.t0)
        let (hub, _) = try await Self.hub()
        let executor = DeviceActionExecutor(hub: hub, clock: clock)

        let (stopped, stoppedRows) = try await Self.runFlow("stop", executor, clock: clock)
        #expect(stopped.run.status == .failed)
        #expect(stopped.run.error?.code == "device_unreachable")
        #expect(stoppedRows.last?.status == .failed)
        #expect(stoppedRows.last?.output == nil)

        let (continued, continuedRows) = try await Self.runFlow("continue", executor, clock: clock)
        #expect(continued.run.status == .succeeded)
        #expect(continuedRows.last?.status == .failed)
        #expect(continuedRows.last?.error?.code == "device_unreachable")
    }

    // MARK: - List form

    @Test("list form: a failed read is a null reading with its error; the others are intact")
    func listOneFailure() async throws {
        let (hub, backend) = try await Self.hub()
        let simulated = backend.inner
        // The humidifier has a last known value; the failed reading must not show it as `value`.
        await simulated.simulate(.stateChanged(
            device: Fix.humidifierID, capability: .humidity, value: 55, previous: nil, at: Fix.t0
        ))
        await eventually("the hub to record humidity 55") { await hub.lastKnownValue(Fix.humidifierID, .humidity) == 55
        }
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let config = Self.list([Self.climateID, Fix.humidifierID, Self.officeID], "humidity")
        let output = try await executor.execute(Fix.input(config)).output
        #expect(output["capability"] == "humidity")
        #expect(output["capability_name"] == "Humidity")
        #expect(output["count"] == 3)
        #expect(output["failed_count"] == 1)
        #expect(output["observed_at"] == .string(Self.t0Text))
        #expect(output["stale_count"] == nil)
        let readings = try #require(output["readings"]?.arrayValue)
        #expect(readings.map { $0["device"]?["id"] } == [Self.climateID, Fix.humidifierID, Self.officeID].map {
            .string($0.rawValue)
        })
        #expect(readings.map { $0["value"] } == [48, .null, 41])
        #expect(readings[0]["error"] == .null)
        #expect(readings[2]["error"] == .null)
        let failed = readings[1]
        #expect(failed["value_text"] == .null)
        #expect(failed["previous_value"] == 55)
        #expect(failed["error"]?["code"] == "device_unreachable")
        #expect(failed["error"]?["message"]?.stringValue?.isEmpty == false)
        #expect(failed["stale"] == nil)
        #expect(await backend.writes == 0)
    }

    @Test("list form: when every read fails (here by timeout) the action still succeeds")
    func listAllFail() async throws {
        let (hub, backend) = try await Self.hub(hanging: [Self.climateID, Self.officeID])
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        let config = Self.list([Self.climateID, Self.officeID], "humidity")
        let task = Task { try await executor.execute(Fix.input(config)) }
        await eventually("both reads to start") { await backend.hungReads == 2 }
        let deadline = Fix.t0.addingTimeInterval(5)
        await eventually("both read timers") { await clock.sleeperDeadlines == [deadline, deadline] }
        await clock.advance(by: 5)
        let result = try await value(of: task, "the list get")
        #expect(result.port == .default)
        #expect(result.output["count"] == 2)
        #expect(result.output["failed_count"] == 2)
        #expect(result.output["observed_at"] == "2026-09-30T12:00:05Z")
        let readings = try #require(result.output["readings"]?.arrayValue)
        #expect(readings.allSatisfy { $0["value"] == .null && $0["error"]?["code"] == "timeout" })
        #expect(readings.map { $0["previous_value"] } == [48, 41])
        await backend.release()
    }

    @Test("device_ids with one entry uses the list form, and a failure there does not fail the action")
    func listOfOne() async throws {
        let (hub, _) = try await Self.hub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let ok = try await executor.execute(Fix.input(Self.list([Self.climateID], "humidity"))).output
        #expect(ok["count"] == 1)
        #expect(ok["readings"]?[0]?["value"] == 48)
        let failed = try await executor.execute(Fix.input(Self.list([Fix.humidifierID], "humidity"))).output
        #expect(failed["failed_count"] == 1)
        #expect(failed["readings"]?[0]?["error"]?["code"] == "device_unreachable")
    }

    @Test("\"any\" reads every device reporting the capability, by name; none matching is an empty list")
    func anyDevice() async throws {
        let (hub, backend) = try await Self.hub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let output = try await executor.execute(Fix.input(Self.get(["device_id": "any"], "humidity"))).output
        let readings = try #require(output["readings"]?.arrayValue)
        #expect(readings.map { $0["device"]?["name"] } == [
            "Living Room Climate",
            "Nursery Humidifier",
            "Office Air Monitor",
        ])
        #expect(readings.map { $0["value"] } == [48, .null, 41])
        #expect(output["count"] == 3)
        #expect(output["failed_count"] == 1)
        #expect(await backend.reads == 3)

        let none = try await executor.execute(Fix.input(Self.get(["device_id": "any"], "smoke"))).output
        #expect(none["readings"] == [])
        #expect(none["count"] == 0)
        #expect(none["failed_count"] == 0)
        #expect(none["capability"] == "smoke")
    }

    @Test("\"any\" is rejected in set mode")
    func anyInSet() async throws {
        let (hub, backend) = try await Self.hub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        await Self.expectError("invalid_config", executor, ["device_id": "any", "capability": "on_off", "value": true])
        #expect(await backend.writes == 0)
    }

    // MARK: - Configuration errors and writes

    @Test("configuration errors fail both forms before any read")
    func configErrors() async throws {
        let (hub, backend) = try await Self.hub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let unknown = DeviceID(backend: "homekit", accessory: "nope", service: "nope")
        await Self.expectError("device_not_found", executor, Self.single(unknown, "humidity"))
        await Self.expectError("device_not_found", executor, Self.list([Self.climateID, unknown], "humidity"))
        await Self.expectError("unsupported_capability", executor, Self.single(Fix.lampID, "humidity"))
        await Self.expectError("unsupported_capability", executor, Self.list([Self.climateID, Fix.lampID], "humidity"))
        await Self.expectError("invalid_config", executor, Self.single(Self.climateID, "warp"))
        await Self.expectError("invalid_config", executor, Self.get(["device_id": "lamp"], "humidity"))
        #expect(await backend.reads == 0)
    }

    @Test("get reads non-writable capabilities, ignores value/verify/transition_ms and never writes")
    func neverWrites() async throws {
        let (hub, backend) = try await Self.hub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        var config = Self.single(Fix.lampID, "brightness")
        config["value"] = 99
        config["verify"] = true
        config["transition_ms"] = 400
        let output = try await executor.execute(Fix.input(config)).output
        #expect(output["value"] == 60)
        let motion = try await executor.execute(Fix.input(Self.single(Fix.motionID, "motion"))).output
        #expect(motion["value"] == true)
        _ = try await executor.execute(Fix.input(Self.get(["device_id": "any"], "on_off")))
        #expect(await backend.writes == 0)
        #expect(try await hub.read(Fix.lampID, .brightness) == 60)
    }

    @Test("cancelling the run during a read throws CancellationError")
    func cancellation() async throws {
        let (hub, backend) = try await Self.hub(hanging: [Self.climateID])
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        let task = Task { try await executor.execute(Fix.input(Self.list([Self.climateID], "humidity"))) }
        await eventually("the read to start") { await backend.hungReads == 1 }
        await waitForSleeper(on: clock)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await value(of: task, "the cancelled get") }
        await backend.release()
    }
}
