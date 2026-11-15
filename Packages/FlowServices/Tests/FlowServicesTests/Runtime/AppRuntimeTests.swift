import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation
import Testing

/// AppRuntime end to end on SimulatedBackend + ManualClock + in-memory stores (ADR 0026 §6).
@Suite("AppRuntime", .timeLimit(.minutes(1)))
struct AppRuntimeTests {
    typealias Harness = RuntimeHarness

    @Test("start() reaches running with the backend connected and health reported")
    func startsRunning() async throws {
        let harness = try Harness()
        try await harness.start()
        let status = await harness.runtime.status
        #expect(status.state == .running)
        #expect(status.backendStates["homekit"] == .connected)
        #expect(status.backendStates["counter"] == .connected)
        #expect(status.deviceCount > 0)
        #expect(status.homeKitHealth?.reachableCount == 7)
        #expect(status.flowCount == 0)
        #expect(status.webhook == .stopped)
        await harness.runtime.stop()
    }

    @Test("start() is running before a slow backend connects; it shows connected once connect returns")
    func startDoesNotWaitForConnect() async throws {
        let clock = ManualClock(now: RuntimeHarness.t0)
        let slow = SlowBackend(clock: clock, connectAt: RuntimeHarness.t0.addingTimeInterval(8))
        let harness = try Harness(clock: clock, extraBackends: [slow])
        await harness.runtime.start()
        var status = await harness.runtime.status
        #expect(status.state == .running)
        #expect(status.backendStates["slow"] == .connecting)
        #expect(await harness.clock.now == RuntimeHarness.t0)

        // Triggers registered before the hub knows the device still fire once it connects.
        let flow = try await harness.save(Harness.flow("early", trigger: .deviceEvent, Harness.deviceTrigger()))
        #expect(await harness.runtime.status.registeredTriggers == ["device_event": 1])

        await waitForSleeper(on: clock, deadline: RuntimeHarness.t0.addingTimeInterval(8))
        await clock.advance(by: 8)
        try await harness.waitUntil("slow backend connected") {
            await harness.runtime.status.backendStates["slow"] == .connected
        }
        status = await harness.runtime.status
        #expect(status.backendStates["homekit"] == .connected)
        #expect(status.deviceCount > 0)
        await harness.setTemperature(24, from: 21.3)
        #expect(try await harness.finishedRun(of: flow.id).status == .succeeded)
        await harness.runtime.stop()
    }

    @Test("runFixture registers the device trigger; a device change runs the Flow down the true branch")
    func fixtureRunsOnDeviceChange() async throws {
        let harness = try Harness()
        try await harness.start()
        let mapping = DeviceMapping(devices: ["living_room_sensor": Harness.climateID.rawValue])
        let flow = try await harness.runtime.runFixture(
            url: Harness.fixture("runner/condition-branches.flow.json"),
            mapping: mapping,
            enable: true
        )
        #expect(flow.enabled)
        var status = await harness.runtime.status
        #expect(status.registeredTriggers == ["device_event": 1])
        #expect(status.enabledFlowCount == 1)
        #expect(status.triggerIssues.isEmpty)

        await harness.setTemperature(75, from: 21.3)
        let run = try await harness.finishedRun(of: flow.id)
        #expect(run.status == .succeeded)
        let repository = try #require(await harness.runtime.runRepository)
        let executions = try await repository.executions(of: run.id)
        #expect(executions.map(\.actionSlug.rawValue) == ["sensor_reading", "is_hot", "when_hot"])
        #expect(executions.last?.output?["branch"] == "true")
        status = await harness.runtime.status
        #expect(status.lastRun?.runID == run.id)
        #expect(status.lastRun?.status == .succeeded)
        #expect(status.runningRuns == 0)
        /// The recorder appends from a `Task` per event, so the last event can land after the run is visible.
        func finishedLine(_ events: [RuntimeEvent]) -> Bool {
            events.map(\.consoleLine).contains {
                $0.hasPrefix("run finished flow=runner_condition_branches") && $0.contains("succeeded")
            }
        }
        try await harness.waitUntil("the run finished event to be recorded") {
            await finishedLine(harness.events.events)
        }
        #expect(await finishedLine(harness.events.events))
        await harness.runtime.stop()
    }

    @Test("runFixture without enable saves the Flow disabled: no trigger registers and a device change runs nothing")
    func fixtureImportsDisabledByDefault() async throws {
        let harness = try Harness()
        try await harness.start()
        let mapping = DeviceMapping(devices: ["living_room_sensor": Harness.climateID.rawValue])
        let flow = try await harness.runtime.runFixture(
            url: Harness.fixture("runner/condition-branches.flow.json"),
            mapping: mapping,
            enable: false
        )
        #expect(!flow.enabled)
        let status = await harness.runtime.status
        #expect(status.registeredTriggers.isEmpty)
        #expect(status.enabledFlowCount == 0)
        let stored = try #require(await harness.runtime.flowRepository?.flow(id: flow.id))
        #expect(!stored.enabled)
        await harness.setTemperature(75, from: 21.3)
        #expect(try await harness.runs(of: flow.id).isEmpty)
        await harness.runtime.stop()
    }

    @Test("a schedule trigger fires when the manual clock advances")
    func scheduleFires() async throws {
        let harness = try Harness()
        try await harness.start()
        let flow = try await harness.save(Harness.flow(
            "ticker",
            trigger: .schedule,
            ["mode": "interval", "expression": "1m"]
        ))
        #expect(await harness.runtime.status.registeredTriggers == ["schedule": 1])
        await waitForSleeper(on: harness.clock, deadline: Harness.t0.addingTimeInterval(60))
        await harness.clock.advance(by: 60)
        let run = try await harness.finishedRun(of: flow.id)
        #expect(run.status == .succeeded)
        #expect(run.triggerActionID == flow.actions.first?.id)
        await harness.runtime.stop()
    }

    @Test("a webhook trigger gets a generated credential and a request starts a run (202)")
    func webhookStartsRun() async throws {
        let harness = try Harness()
        try await harness.start()
        let flow = try await harness.save(Harness.flow("doorbell", trigger: .webhook, ["path": "ring"]))
        let status = await harness.runtime.status
        #expect(status.registeredTriggers == ["webhook": 1])
        guard case let .listening(port) = status.webhook else {
            await withKnownIssue("loopback listener could not bind: \(status.webhook)") {
                Issue.record("listener unavailable")
            }
            return
        }
        #expect(try await harness.secrets.names() == ["webhook.doorbell.start"])
        let secret = try #require(try await harness.secrets.secret(named: "webhook.doorbell.start"))
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/hooks/ring")))
        request.httpMethod = "POST"
        request.setValue(secret, forHTTPHeaderField: "X-Sereno-Secret")
        let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 202)
        let run = try await harness.finishedRun(of: flow.id)
        #expect(run.status == .succeeded)
        await harness.runtime.stop()
    }

    @Test("wait for flow result answers 200 with the Flow's return value")
    func webhookWaitsForResult() async throws {
        let harness = try Harness()
        try await harness.start()
        let config: [String: JSONValue] = ["path": "ask", "secret": "hook", "respond_with": "wait for flow result"]
        try await harness.secrets.setSecret("s3cret", named: "hook")
        try await harness.save(Harness.flow("oracle", trigger: .webhook, config))
        guard case let .listening(port) = await harness.runtime.status.webhook else {
            await withKnownIssue("loopback listener could not bind") { Issue.record("listener unavailable") }
            return
        }
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(port)/hooks/ask?secret=s3cret")))
        request.httpMethod = "POST"
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(try JSONDecoder().decode(JSONValue.self, from: data) == ["ok": true])
        await harness.runtime.stop()
    }

    @Test("apply(flow:) with the Flow disabled unregisters; setEnabled re-registers and disables")
    func applyAndSetEnabled() async throws {
        let harness = try Harness()
        try await harness.start()
        var flow = try await harness.save(Harness.flow("warmth", trigger: .deviceEvent, Harness.deviceTrigger()))
        #expect(await harness.runtime.status.registeredTriggers == ["device_event": 1])

        flow.enabled = false
        try await harness.save(flow)
        var status = await harness.runtime.status
        #expect(status.registeredTriggers.isEmpty)
        #expect(status.enabledFlowCount == 0)
        #expect(status.flowCount == 1)

        let enabled = try await harness.runtime.setEnabled(flowID: flow.id, enabled: true)
        #expect(enabled.enabled)
        #expect(await harness.runtime.status.registeredTriggers == ["device_event": 1])
        await harness.setTemperature(30, from: 21.3)
        _ = try await harness.finishedRun(of: flow.id)

        try await harness.runtime.setEnabled(flowID: flow.id, enabled: false)
        status = await harness.runtime.status
        #expect(status.registeredTriggers.isEmpty)
        await #expect(throws: AppRuntimeError.self) {
            try await harness.runtime.setEnabled(flowID: FlowID(), enabled: true)
        }
        await harness.runtime.stop()
    }

    @Test("wake() calls through to every resubscribing backend")
    func wakeCallsThrough() async throws {
        let harness = try Harness()
        await harness.runtime.wake()
        #expect(await harness.counter.resubscribes == 0)
        try await harness.start()
        await harness.runtime.wake()
        await harness.runtime.wake()
        #expect(await harness.counter.resubscribes == 2)
        await harness.runtime.stop()
    }

    @Test("stop() aborts running runs and leaves nothing running")
    func stopLeavesNothingRunning() async throws {
        let harness = try Harness()
        try await harness.start()
        var flow = Harness.flow("slow", trigger: .deviceEvent, Harness.deviceTrigger())
        flow.actions[1] = Action(slug: "echo", type: .delay, name: "Wait", config: ["duration": "1h"])
        flow = try await harness.save(flow)
        await harness.setTemperature(25, from: 21.3)
        try await harness.waitUntil("a running run") { await harness.runtime.status.runningRuns == 1 }
        let repository = try #require(await harness.runtime.runRepository)
        // The run is recorded before its Delay step is; stop only once the step is running too.
        try await harness.waitUntil("the delay step running") {
            guard let run = try? await repository.runs(flowID: flow.id).first else { return false }
            return await (try? repository.executions(of: run.id).count) == 2
        }

        await harness.runtime.stop()
        let status = await harness.runtime.status
        #expect(status.state == .stopped)
        #expect(status.runningRuns == 0)
        #expect(status.registeredTriggers.isEmpty)
        #expect(status.webhook == .stopped)
        let runs = try await repository.runs(flowID: flow.id)
        #expect(runs.map(\.status) == [.aborted])
        #expect(runs.first?.error?.code == "cancelled")
        let executions = try await repository.executions(of: #require(runs.first?.id))
        #expect(executions.map(\.status) == [.succeeded, .cancelled])
    }

    @Test("an invalid trigger config is a trigger issue and does not block the other Flows")
    func invalidTriggerIsAnIssue() async throws {
        let harness = try Harness()
        try await harness.start()
        var broken = try await harness.save(
            Harness.flow("broken", trigger: .schedule, ["mode": "interval", "expression": "1s"])
        )
        try await harness.save(Harness.flow("solar", trigger: .schedule, ["mode": "sunset"]))
        let good = try await harness.save(Harness.flow("fine", trigger: .deviceEvent, Harness.deviceTrigger()))
        let status = await harness.runtime.status
        #expect(status.registeredTriggers == ["device_event": 1])
        #expect(status.triggerIssues.map(\.flowSlug).sorted() == ["broken", "solar"])
        #expect(status.triggerIssues.allSatisfy { $0.actionSlug == "start" && $0.message.hasPrefix("invalid_config") })
        await harness.setTemperature(28, from: 21.3)
        #expect(try await harness.finishedRun(of: good.id).status == .succeeded)

        broken.actions[0].config["expression"] = "1m"
        try await harness.save(broken)
        #expect(await harness.runtime.status.triggerIssues.map(\.flowSlug) == ["solar"])
        await harness.runtime.stop()
    }

    @Test("store write failures are counted, and the run still completes")
    func storeWriteFailuresAreCounted() async throws {
        let harness = try Harness(runStore: { _ in FailingRunStore() })
        try await harness.start()
        try await harness.save(Harness.flow("unsaved", trigger: .deviceEvent, Harness.deviceTrigger()))
        await harness.setTemperature(26, from: 21.3)
        try await harness.waitUntil("the run to finish") {
            await harness.runtime.status.lastRun?.status == .succeeded
        }
        /// run started + 2 executions started/finished + run finished. `lastRun` is updated before the final write
        /// fails, so wait for the counter rather than read it at once. The counter moves before the event is
        /// published, and the recorder appends from a `Task` per event, so wait for the events too.
        func failureCount() async -> Int {
            await harness.events.events.count(where: {
                if case .storeWriteFailed = $0 {
                    return true
                }
                return false
            })
        }
        try await harness.waitUntil("the write failures to be counted and recorded") {
            let counted = await harness.runtime.status.storeWriteFailures
            let recorded = await failureCount()
            return counted == 6 && recorded == 6
        }
        #expect(await harness.runtime.status.storeWriteFailures == 6)
        #expect(await failureCount() == 6)
        await harness.runtime.stop()
    }

    @Test("a database that cannot open leaves the runtime failed")
    func startFailure() async throws {
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(databaseURL: URL(filePath: "/dev/null/nope/app.sqlite")),
            backends: [],
            clock: ManualClock(now: Harness.t0),
            notificationChannels: [],
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        guard case .failed = await runtime.status.state else {
            Issue.record("expected .failed")
            return
        }
        await #expect(throws: AppRuntimeError.notRunning) {
            try await runtime.runFixture(url: Harness.fixture("runner/delay.flow.json"), enable: false)
        }
    }
}
