import DeviceKit
import FlowEngine
import Foundation
import Testing

/// DeviceActionExecutor on DeviceHub + SimulatedBackend/ScriptedBackend + ManualClock (PRD §7.2 A2, ADR 0025 §4).
@Suite("DeviceActionExecutor", .timeLimit(.minutes(1)))
struct DeviceActionExecutorTests {
    typealias Fix = ExecutorFixture

    static func expectError(
        _ code: String,
        _ executor: DeviceActionExecutor,
        _ config: [String: JSONValue],
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        do {
            _ = try await executor.execute(Fix.input(config))
            Issue.record("Expected \(code)", sourceLocation: sourceLocation)
        } catch let error as ActionError {
            #expect(error.code == code, sourceLocation: sourceLocation)
        } catch {
            Issue.record("Unexpected \(error)", sourceLocation: sourceLocation)
        }
    }

    // MARK: - Verified writes

    @Test("a write confirmed by its stateChanged event is verified at once")
    func verifiedByEvent() async throws {
        let hub = try await Fix.fixtureHub()
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        let result = try await executor.execute(Fix.input(Fix.config(Fix.lampID, "brightness", 30)))
        #expect(result.port == .default)
        #expect(result.output == [
            "device": [
                "id": .string(Fix.lampID.rawValue), "name": "Living Room Lamp", "home": .null, "room": "Living Room",
                "type": "light",
            ],
            "capability": "brightness",
            "requested_value": 30,
            "confirmed_value": 30,
            "confirmed_by": "notification",
            "verified": true,
            "latency_ms": 0,
        ])
        #expect(try await hub.read(Fix.lampID, .brightness) == 30)
    }

    @Test("the value is rendered from the context")
    func rendersValue() async throws {
        let hub = try await Fix.fixtureHub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let input = Fix.input(Fix.config(Fix.lampID, "brightness", "{{ level }}"), context: ["level": 42])
        let result = try await executor.execute(input)
        #expect(result.output["requested_value"] == 42)
        #expect(result.output["verified"] == true)
    }

    @Test("with no event, the executor reads back at 1 s, not at the 5 s deadline")
    func verifiedByEarlyRead() async throws {
        let hub = await Fix.scriptedHub(.silent)
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        let task = Task { try await executor.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 80))) }
        await waitForSleeper(on: clock, deadline: Fix.t0.addingTimeInterval(1))
        await clock.advance(by: 1)
        let output = try await value(of: task, "the Device Action run").output
        #expect(output["confirmed_value"] == 80)
        #expect(output["confirmed_by"] == "read")
        #expect(output["verified"] == true)
        #expect(output["latency_ms"] == 1000)
    }

    @Test("a notification at 0.5 s confirms before the 1 s read-back")
    func notificationBeforeEarlyRead() async throws {
        let (hub, backend) = await Fix.scripted(.stubborn)
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        let task = Task { try await executor.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 80))) }
        await waitForSleeper(on: clock, deadline: Fix.t0.addingTimeInterval(1))
        await clock.advance(by: 0.5)
        await backend.emit(.stateChanged(
            device: Fix.quietID,
            capability: .brightness,
            value: 80,
            previous: 10,
            at: Fix.t0
        ))
        let output = try await value(of: task, "the Device Action run").output
        #expect(output["confirmed_value"] == 80)
        #expect(output["confirmed_by"] == "notification")
        #expect(output["verified"] == true)
        #expect(output["latency_ms"] == 500)
    }

    @Test("a read-back mismatch at 1 s keeps waiting; the final read at the deadline is verified: false")
    func mismatchByReadBack() async throws {
        let hub = await Fix.scriptedHub(.stubborn)
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        let task = Task { try await executor.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 80))) }
        await waitForSleeper(on: clock, deadline: Fix.t0.addingTimeInterval(1))
        await clock.advance(by: 1)
        await waitForSleeper(on: clock, deadline: Fix.t0.addingTimeInterval(5))
        #expect(await clock.sleeperDeadlines == [Fix.t0.addingTimeInterval(5)])
        await clock.advance(by: 4)
        let output = try await value(of: task, "the Device Action run").output
        #expect(output["requested_value"] == 80)
        #expect(output["confirmed_value"] == 10)
        #expect(output["confirmed_by"] == "read")
        #expect(output["verified"] == false)
        #expect(output["latency_ms"] == 5000)
    }

    @Test("readBackAfter at or past the verify timeout disables the early read")
    func earlyReadDisabled() async throws {
        let hub = await Fix.scriptedHub(.silent)
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock, verifyTimeout: 5, readBackAfter: 5)
        let task = Task { try await executor.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 80))) }
        await waitForSleeper(on: clock, deadline: Fix.t0.addingTimeInterval(5))
        #expect(await clock.sleeperDeadlines == [Fix.t0.addingTimeInterval(5)])
        await clock.advance(by: 5)
        let output = try await value(of: task, "the Device Action run").output
        #expect(output["confirmed_by"] == "read")
        #expect(output["latency_ms"] == 5000)
    }

    @Test("a confirming event with another value is verified: false; a numeric string still verifies")
    func confirmationByEvent() async throws {
        let executor = await DeviceActionExecutor(hub: Fix.scriptedHub(.echo(55)), clock: ManualClock(now: Fix.t0))
        let mismatch = try await executor.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 80))).output
        #expect(mismatch["confirmed_value"] == 55)
        #expect(mismatch["confirmed_by"] == "notification")
        #expect(mismatch["verified"] == false)

        let loose = await DeviceActionExecutor(hub: Fix.scriptedHub(.echo("80")), clock: ManualClock(now: Fix.t0))
        let matched = try await loose.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 80))).output
        #expect(matched["verified"] == true)
    }

    @Test("a snapped write confirmed by notification is verified against the value written, not the request")
    func snappedWriteVerifiedByNotification() async throws {
        let hub = await Fix.scriptedHub(.snapping(step: 25, notify: true))
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let output = try await executor.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 30))).output
        #expect(output["requested_value"] == 30)
        #expect(output["confirmed_value"] == 25)
        #expect(output["confirmed_by"] == "notification")
        #expect(output["verified"] == true)
        #expect(output["written_value"] == nil)
    }

    @Test("a snapped write with no event is confirmed by the 1 s read-back, not the 5 s deadline")
    func snappedWriteVerifiedByEarlyRead() async throws {
        let hub = await Fix.scriptedHub(.snapping(step: 25, notify: false))
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        let task = Task { try await executor.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 30))) }
        await waitForSleeper(on: clock, deadline: Fix.t0.addingTimeInterval(1))
        await clock.advance(by: 1)
        let output = try await value(of: task, "the Device Action run").output
        #expect(output["requested_value"] == 30)
        #expect(output["confirmed_value"] == 25)
        #expect(output["confirmed_by"] == "read")
        #expect(output["verified"] == true)
        #expect(output["latency_ms"] == 1000)
    }

    @Test("verify: false writes without waiting")
    func verifyFalse() async throws {
        let hub = await Fix.scriptedHub(.silent)
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        var config = Fix.config(Fix.quietID, "brightness", 70)
        config["verify"] = false
        config["transition_ms"] = 400
        let output = try await executor.execute(Fix.input(config)).output
        #expect(output["confirmed_value"] == .null)
        #expect(output["confirmed_by"] == .null)
        #expect(output["verified"] == false)
        #expect(output["latency_ms"] == 0)
        #expect(await clock.sleeperDeadlines.isEmpty)
        #expect(try await hub.read(Fix.quietID, .brightness) == 70)
    }

    @Test("cancelling the run during the verify wait throws CancellationError")
    func cancellationDuringWait() async throws {
        let hub = await Fix.scriptedHub(.silent)
        let clock = ManualClock(now: Fix.t0)
        let executor = DeviceActionExecutor(hub: hub, clock: clock)
        let task = Task { try await executor.execute(Fix.input(Fix.config(Fix.quietID, "brightness", 80))) }
        await waitForSleeper(on: clock)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await value(of: task, "the cancelled Device Action run") }
    }

    // MARK: - Errors

    @Test("unreachable, not writable, invalid value, unknown device, unsupported capability, bad config")
    func errors() async throws {
        let executor = try await DeviceActionExecutor(hub: Fix.fixtureHub(), clock: ManualClock(now: Fix.t0))
        await Self.expectError("device_unreachable", executor, Fix.config(Fix.humidifierID, "on_off", true))
        await Self.expectError("capability_not_writable", executor, Fix.config(Fix.motionID, "motion", true))
        await Self.expectError("invalid_value", executor, Fix.config(Fix.lampID, "brightness", 150))
        await Self.expectError("invalid_value", executor, Fix.config(Fix.lampID, "brightness", "30"))
        let unknown = DeviceID(backend: "homekit", accessory: "nope", service: "nope")
        await Self.expectError("device_not_found", executor, Fix.config(unknown, "on_off", true))
        await Self.expectError("unsupported_capability", executor, Fix.config(Fix.motionID, "brightness", 10))
        await Self.expectError("invalid_config", executor, ["device_id": .string(Fix.lampID.rawValue)])
        await Self.expectError("invalid_config", executor, Fix.config(Fix.lampID, "warp", 1))
        let malformed: [String: JSONValue] = ["device_id": "lamp", "capability": "on_off", "value": true]
        await Self.expectError("invalid_config", executor, malformed)
    }

    @Test("a backend DeviceError maps to its code")
    func backendErrorMaps() async {
        let failure = DeviceError.backendUnavailable(backend: "quiet", reason: "offline")
        let executor = await DeviceActionExecutor(
            hub: Fix.scriptedHub(.failing(failure)),
            clock: ManualClock(now: Fix.t0)
        )
        await Self.expectError("backend_unavailable", executor, Fix.config(Fix.quietID, "on_off", false))
    }

    @Test("a backend's invalid-value refusal reaches the step's error without the value")
    func refusedWriteCarriesNoValue() async {
        let leak = "leaky-token-7731"
        let failure = DeviceError.invalidValue(.onOff, .string(leak))
        let executor = await DeviceActionExecutor(
            hub: Fix.scriptedHub(.failing(failure)),
            clock: ManualClock(now: Fix.t0)
        )
        do {
            _ = try await executor.execute(Fix.input(Fix.config(Fix.quietID, "on_off", true)))
            Issue.record("Expected invalid_value")
        } catch let error as ActionError {
            #expect(error.code == "invalid_value")
            #expect(error.message == "The value is not valid for on_off.")
            #expect(!error.message.contains(leak))
        } catch {
            Issue.record("Unexpected \(error)")
        }
    }

    // MARK: - device_ids[]

    @Test("device_ids[] writes in order and emits results")
    func multipleDevices() async throws {
        let hub = try await Fix.fixtureHub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let config: [String: JSONValue] = [
            "device_ids": [.string(Fix.lampID.rawValue), .string(Fix.kitchenID.rawValue)],
            "capability": "brightness",
            "value": 25,
        ]
        let output = try await executor.execute(Fix.input(config)).output
        let results = try #require(output["results"]?.arrayValue)
        #expect(results.map { $0["device"]?["id"] } == [.string(Fix.lampID.rawValue), .string(Fix.kitchenID.rawValue)])
        #expect(results.allSatisfy { $0["verified"] == true })
        #expect(try await hub.read(Fix.kitchenID, .brightness) == 25)
    }

    @Test("device_ids[] stops at the first error")
    func multipleDevicesStopOnError() async throws {
        let hub = try await Fix.fixtureHub()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let config: [String: JSONValue] = [
            "device_ids": [
                .string(Fix.lampID.rawValue), .string(Fix.humidifierID.rawValue), .string(Fix.tvPlugID.rawValue),
            ],
            "capability": "on_off",
            "value": false,
        ]
        await Self.expectError("device_unreachable", executor, config)
        #expect(try await hub.read(Fix.lampID, .onOff) == false)
        #expect(try await hub.read(Fix.tvPlugID, .onOff) == true)
    }
}

/// `DeviceActionExecutor.check` with capability aliases (ADR 0037 §3, §7): legacy first, then the alias table; a
/// custom write needs a Writable alias and a value its kind accepts; HomeKit's read-only flag still wins.
@Suite("DeviceActionExecutor and capability aliases", .timeLimit(.minutes(1)))
struct DeviceActionAliasTests {
    typealias Alias = AliasFixture

    static func executor(_ hub: DeviceHub) -> DeviceActionExecutor {
        DeviceActionExecutor(hub: hub, clock: ManualClock(now: ExecutorFixture.t0))
    }

    static func config(_ capability: String, _ value: JSONValue) -> [String: JSONValue] {
        ExecutorFixture.config(Alias.hubID, capability, value)
    }

    @Test("a custom without an alias, or with Writable off, is not writable and never reaches the backend")
    func writableOff() async {
        let (hub, backend) = await Alias.vendorHub([Alias.relayAlias(writable: false)])
        await DeviceActionExecutorTests.expectError(
            "capability_not_writable", Self.executor(hub), Self.config("custom(\(Alias.relay))", true)
        )
        await DeviceActionExecutorTests.expectError(
            "capability_not_writable", Self.executor(hub), Self.config("on_off", true)
        )
        await DeviceActionExecutorTests.expectError(
            "capability_not_writable", Self.executor(hub), Self.config("custom(\(Alias.mode))", 1)
        )
        #expect(await backend.writes.isEmpty)
    }

    @Test("a custom write is checked against the alias's list or range")
    func validatedAgainstAlias() async {
        let range = Alias.number(Alias.warmth, "Warmth", unit: "°C", min: 5, max: 30, writable: true)
        let (hub, backend) = await Alias.vendorHub([Alias.modeAlias(writable: true), range])
        let executor = Self.executor(hub)
        await DeviceActionExecutorTests.expectError(
            "invalid_value", executor, Self.config("custom(\(Alias.mode))", 5)
        )
        await DeviceActionExecutorTests.expectError(
            "invalid_value", executor, Self.config("custom(\(Alias.warmth))", 31)
        )
        #expect(await backend.writes.isEmpty)
    }

    @Test("a Writable custom is written and verified by the custom's own notification")
    func writesCustom() async throws {
        let (hub, backend) = await Alias.vendorHub([Alias.modeAlias(writable: true)])
        let output = try await Self.executor(hub).execute(ExecutorFixture.input(Self.config(
            "custom(\(Alias.mode))", 2
        ))).output
        #expect(output["capability"] == .string("custom(\(Alias.mode))"))
        #expect(output["verified"] == true)
        #expect(output["confirmed_by"] == "notification")
        #expect(await backend.writes == [.custom(Alias.mode)])
    }

    @Test("a treated standard slug is written as its custom and confirmed by the custom's notification")
    func writesTreated() async throws {
        let (hub, backend) = await Alias.vendorHub([Alias.relayAlias(writable: true)])
        let output = try await Self.executor(hub).execute(ExecutorFixture.input(Self.config("on_off", true))).output
        #expect(output["capability"] == "on_off")
        #expect(output["verified"] == true)
        #expect(output["confirmed_by"] == "notification")
        #expect(await backend.writes == [.custom(Alias.relay)])
    }

    @Test("HomeKit's read-only flag wins over Writable")
    func homeKitReadOnlyWins() async {
        var device = Alias.vendorHub
        device.readOnlyCapabilities = [.custom(Alias.relay)]
        let (hub, backend) = await Alias.vendorHub([Alias.relayAlias(writable: true)], device: device)
        await DeviceActionExecutorTests.expectError(
            "capability_not_writable", Self.executor(hub), Self.config("custom(\(Alias.relay))", true)
        )
        await DeviceActionExecutorTests.expectError(
            "capability_not_writable", Self.executor(hub), Self.config("on_off", true)
        )
        #expect(await backend.writes.isEmpty)
    }

    @Test("get mode reads a treated slug through its custom")
    func getTreated() async throws {
        let (hub, backend) = await Alias.vendorHub([Alias.warmthAlias])
        var config = Self.config("temperature", .null)
        config["mode"] = "get"
        config["value"] = nil
        let output = try await Self.executor(hub).execute(ExecutorFixture.input(config)).output
        #expect(output["value"] == 21.5)
        #expect(await backend.reads == [.custom(Alias.warmth)])
    }
}
