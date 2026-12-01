import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Testing

/// The runtime API FlowUI drives (slice 6, task 6.6), on SimulatedBackend + ManualClock + in-memory stores.
@Suite("AppRuntime UI API", .timeLimit(.minutes(1)))
struct AppRuntimeUITests {
    typealias Harness = RuntimeHarness

    /// start (device event) → calc (Transform) → gate (Condition) → after (Transform, on true and false).
    private func labFlow(_ slug: Slug = "lab", enabled: Bool = true) -> Flow {
        Flow(
            slug: slug,
            name: "Lab",
            enabled: enabled,
            actions: [
                Action(slug: "start", type: .deviceEvent, name: "Start", config: Harness.deviceTrigger()),
                Action(
                    slug: "calc",
                    type: .transform,
                    name: "Calc",
                    config: ["template": ["label": "v={{ trigger.value }}", "n": "{{ trigger.value }}"]]
                ),
                Action(slug: "gate", type: .condition, name: "Gate", config: [
                    "match": "all",
                    "rules": [["left": "{{ calc.n }}", "operator": ">=", "right": "70"]],
                ]),
                Action(slug: "after", type: .transform, name: "After", config: ["template": ["ran": true]]),
            ],
            edges: [
                Edge(from: "start", to: "calc"),
                Edge(from: "calc", to: "gate"),
                Edge(from: "gate", port: .true, to: "after"),
                Edge(from: "gate", port: .false, to: "after"),
            ]
        )
    }

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        return harness
    }

    private func id(_ flow: Flow, _ slug: Slug) throws -> ActionID {
        try #require(flow.action(slug)).id
    }

    /// Waits for `count` finished runs of the Flow and returns them, oldest first.
    private func finished(_ harness: Harness, _ flow: Flow, count: Int) async throws -> [Run] {
        try await harness.waitUntil("\(count) finished runs") {
            let runs = try await harness.runs(of: flow.id)
            return runs.count == count && runs.allSatisfy { $0.status != .running }
        }
        return try await harness.runs(of: flow.id).reversed()
    }

    private func executions(_ harness: Harness, _ run: Run) async throws -> [ActionExecution] {
        try await #require(await harness.runtime.runRepository).executions(of: run.id)
    }

    // MARK: - Validation context

    @Test("validationContext reads the stored location, the credential names and the Flow slugs")
    func contextFromStores() async throws {
        let harness = try await started()
        try await harness.runtime.setLocation(latitude: 41.9, longitude: -87.6)
        try await harness.secrets.setSecret("x", named: "api_key")
        try await harness.save(labFlow("one"))
        try await harness.save(labFlow("two"))
        let context = await harness.runtime.validationContext()
        #expect(context.isKnown)
        #expect(context.hasLocation)
        #expect(context.credentialNames == ["api_key"])
        #expect(context.flowSlugs == ["one", "two"])
        await harness.runtime.stop()
    }

    @Test("validationContext reports no location until one is set, and the context drives location_required")
    func contextWithoutLocation() async throws {
        let harness = try await started()
        let solar = Flow(slug: "sun", name: "Sun", actions: [
            Action(slug: "at_sunset", type: .schedule, name: "At sunset", config: ["mode": "sunset"]),
        ])
        var context = await harness.runtime.validationContext()
        #expect(!context.hasLocation)
        #expect(solar.validate(context: context).map(\.code).contains(.locationRequired))
        try await harness.runtime.setLocation(latitude: 41.9, longitude: -87.6)
        context = await harness.runtime.validationContext()
        #expect(!solar.validate(context: context).map(\.code).contains(.locationRequired))
        await harness.runtime.stop()
    }

    @Test("validationContext of a stopped runtime is unknown")
    func contextWhenStopped() async throws {
        let harness = try Harness()
        #expect(await harness.runtime.validationContext() == .unknown)
    }

    // MARK: - runFlow

    @Test("runFlow starts a run from the first enabled trigger with the declared shape as a synthetic event")
    func runFlowSyntheticEvent() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        let runID = try await harness.runtime.runFlow(flowID: flow.id)
        let run = try #require(try await finished(harness, flow, count: 1).first)
        #expect(run.id == runID)
        #expect(run.status == .succeeded)
        #expect(try run.triggerActionID == id(flow, "start"))
        let trigger = try #require(try await executions(harness, run).first)
        #expect(trigger.actionSlug == "start")
        #expect(trigger.input["synthetic"] == true)
        #expect(trigger.input["value"] == .null)
        #expect(trigger.input["previous_value"] == .null)
        #expect(trigger.input["capability"] == "string")
        #expect(trigger.input["device"]?["id"] == "string")
        await harness.runtime.stop()
    }

    @Test("runFlow runs a disabled Flow too")
    func runFlowDisabled() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow(enabled: false))
        _ = try await harness.runtime.runFlow(flowID: flow.id)
        #expect(try await finished(harness, flow, count: 1).first?.status == .succeeded)
        await harness.runtime.stop()
    }

    @Test("runFlow skips a disabled trigger and throws when none is enabled")
    func runFlowNoTrigger() async throws {
        let harness = try await started()
        var flow = labFlow()
        flow.actions[0].enabled = false
        let saved = try await harness.save(flow)
        await #expect(throws: AppRuntimeUIError.noEnabledTrigger(saved.id)) {
            _ = try await harness.runtime.runFlow(flowID: saved.id)
        }
        await harness.runtime.stop()
    }

    @Test("runFlow reports a missing Flow and a stopped runtime")
    func runFlowErrors() async throws {
        let harness = try Harness()
        await #expect(throws: AppRuntimeError.notRunning) { _ = try await harness.runtime.runFlow(flowID: FlowID()) }
        try await harness.start()
        let missing = FlowID()
        await #expect(throws: AppRuntimeError.flowNotFound(missing)) {
            _ = try await harness.runtime.runFlow(flowID: missing)
        }
        await harness.runtime.stop()
    }

    // MARK: - Run from here

    @Test("runFlow(from:) executes the action and what follows it, with the action's last recorded input")
    func runFromHere() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        _ = try await harness.runtime.runFlow(flowID: flow.id)
        let first = try #require(try await finished(harness, flow, count: 1).first)
        let gateInput = try #require(try await executions(harness, first).first { $0.actionSlug == "gate" }).input

        // A later `started_at` keeps the two runs ordered (the repository tie-breaks same-millisecond runs by id).
        await harness.clock.advance(by: 1)
        let runID = try await harness.runtime.runFlow(flowID: flow.id, from: "gate")
        let runs = try await finished(harness, flow, count: 2)
        let second = try #require(runs.last)
        #expect(second.id == runID)
        #expect(second.status == .succeeded)
        let rows = try await executions(harness, second)
        #expect(rows.map(\.actionSlug.rawValue) == ["start", "gate", "after"])
        #expect(rows.allSatisfy { $0.status == .succeeded })
        // The synthetic trigger event is the recorded input stamped `run_from` for the runs drawer.
        var stamped = gateInput
        if case var .object(members) = stamped {
            members["run_from"] = "gate"
            stamped = .object(members)
        }
        #expect(rows[0].input == stamped)
        #expect(rows[1].input == stamped)
        await harness.runtime.stop()
    }

    @Test("runFlow(from:) without history uses the predecessor's declared shape, marked synthetic")
    func runFromHereDeclaredShape() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        _ = try await harness.runtime.runFlow(flowID: flow.id, from: "after")
        let run = try #require(try await finished(harness, flow, count: 1).first)
        let rows = try await executions(harness, run)
        #expect(rows.map(\.actionSlug.rawValue) == ["start", "after"])
        // `after`'s predecessor is the Condition: its declared shape, `any` leaves null.
        #expect(rows[1].input["result"] == "boolean")
        #expect(rows[1].input["synthetic"] == true)
        await harness.runtime.stop()
    }

    @Test("runFlow(from:) a trigger is the same as runFlow; an unknown action throws")
    func runFromHereEdges() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        _ = try await harness.runtime.runFlow(flowID: flow.id, from: "start")
        let run = try #require(try await finished(harness, flow, count: 1).first)
        #expect(try await executions(harness, run).map(\.actionSlug.rawValue) == ["start", "calc", "gate", "after"])
        await #expect(throws: AppRuntimeUIError.actionNotFound("ghost")) {
            _ = try await harness.runtime.runFlow(flowID: flow.id, from: "ghost")
        }
        await harness.runtime.stop()
    }

    // MARK: - rerun

    @Test("rerun starts a second run of the same Flow with the same trigger event")
    func rerunClonesEvent() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        await harness.setTemperature(75, from: 21.3)
        let original = try await harness.finishedRun(of: flow.id)
        await harness.clock.advance(by: 1)
        let newID = try await harness.runtime.rerun(runID: original.id)
        let runs = try await finished(harness, flow, count: 2)
        let copy = try #require(runs.last)
        #expect(copy.id == newID)
        #expect(copy.id != original.id)
        #expect(copy.flowID == original.flowID)
        #expect(copy.triggerActionID == original.triggerActionID)
        let before = try #require(try await executions(harness, original).first)
        let after = try #require(try await executions(harness, copy).first)
        #expect(before.input["value"] == 75)
        #expect(after.input == before.input)
        await harness.runtime.stop()
    }

    @Test("rerun uses the Flow's current version")
    func rerunCurrentVersion() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        _ = try await harness.runtime.runFlow(flowID: flow.id)
        let original = try #require(try await finished(harness, flow, count: 1).first)
        try await harness.save(flow)
        await harness.clock.advance(by: 1)
        _ = try await harness.runtime.rerun(runID: original.id)
        let runs = try await finished(harness, flow, count: 2)
        #expect(runs[0].flowVersion == 1)
        #expect(runs[1].flowVersion == 2)
        await harness.runtime.stop()
    }

    @Test("rerun of an unknown run throws; a stopped runtime throws notRunning")
    func rerunErrors() async throws {
        let harness = try Harness()
        await #expect(throws: AppRuntimeError.notRunning) { _ = try await harness.runtime.rerun(runID: RunID()) }
        try await harness.start()
        let missing = RunID()
        await #expect(throws: AppRuntimeUIError.runNotFound(missing)) {
            _ = try await harness.runtime.rerun(runID: missing)
        }
        await harness.runtime.stop()
    }

    // MARK: - testAction

    @Test("testAction on a Transform returns the real output for a provided input")
    func testTransform() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        let result = try await harness.runtime.testAction(
            flowID: flow.id, actionID: id(flow, "calc"), input: ["value": 5]
        )
        #expect(result.error == nil)
        #expect(result.output?["label"] == "v=5")
        #expect(result.port == .default)
        #expect(result.inputSource == .provided)
        #expect(result.inputUsed == ["value": 5])
        #expect(result.durationMilliseconds >= 0)
        await harness.runtime.stop()
    }

    @Test(
        "testAction on a Condition returns the chosen port",
        arguments: [(75.0, FlowEngine.Port.true), (10.0, FlowEngine.Port.false)]
    )
    func testCondition(value: Double, port: FlowEngine.Port) async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        let result = try await harness.runtime.testAction(
            flowID: flow.id, actionID: id(flow, "gate"), input: .object(["n": .number(value)])
        )
        #expect(result.error == nil)
        #expect(result.port == port)
        #expect(result.output?["result"] == .bool(port == .true))
        await harness.runtime.stop()
    }

    @Test("testAction of a failing template returns the error and records nothing")
    func failingTemplate() async throws {
        let harness = try await started()
        var flow = labFlow()
        flow.actions[1].config = ["template": ["label": "{{ trigger.value | "]]
        let saved = try await harness.save(flow)
        let result = try await harness.runtime.testAction(
            flowID: saved.id, actionID: id(saved, "calc"), input: ["value": 1]
        )
        #expect(result.output == nil)
        #expect(result.port == nil)
        #expect(result.error?.code == "template_error")
        #expect(result.error?.action == "calc")
        #expect(try await harness.runs(of: saved.id).isEmpty)
        await harness.runtime.stop()
    }

    @Test("testAction records no run and no execution even on success")
    func isNotRun() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        _ = try await harness.runtime.testAction(flowID: flow.id, actionID: id(flow, "calc"), input: ["value": 5])
        #expect(try await harness.runs(of: flow.id).isEmpty)
        // The home assignment of the just-saved Flow (ADR 0041 §10) is announced; no run event is.
        let events = await harness.events.events.filter {
            if case .flowsChangedInStore = $0 {
                return false
            }
            return true
        }
        #expect(events.isEmpty)
        await harness.runtime.stop()
    }

    @Test("testAction without input uses the action's last recorded input and names the run")
    func lastRunInput() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        await harness.setTemperature(75, from: 21.3)
        let run = try await harness.finishedRun(of: flow.id)
        let result = try await harness.runtime.testAction(flowID: flow.id, actionID: id(flow, "calc"))
        #expect(result.inputSource == .lastRun(run.id))
        #expect(result.inputUsed["value"] == 75)
        #expect(result.output?["label"] == "v=75")
        #expect(try await harness.runs(of: flow.id).count == 1)
        await harness.runtime.stop()
    }

    @Test("testAction uses upstream outputs of the last run in its context")
    func contextPath() async throws {
        let harness = try await started()
        var flow = labFlow()
        flow.actions[3].config = ["template": [
            "seen": "{{ calc.label }}",
            "now": "{{ now }}",
            "slug": "{{ flow.slug }}",
        ]]
        let saved = try await harness.save(flow)
        await harness.setTemperature(75, from: 21.3)
        _ = try await harness.finishedRun(of: saved.id)
        let result = try await harness.runtime.testAction(flowID: saved.id, actionID: id(saved, "after"))
        #expect(result.error == nil)
        #expect(result.output?["seen"] == "v=75")
        #expect(result.output?["slug"] == "lab")
        #expect(result.output?["now"]?.stringValue?.hasPrefix("2026-09-30T12:00:00") == true)
        await harness.runtime.stop()
    }

    @Test("testAction of an action no run recorded uses a live sample of the trigger (D-45)")
    func testLiveSample() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        let result = try await harness.runtime.testAction(flowID: flow.id, actionID: id(flow, "calc"))
        #expect(result.inputSource == .liveSample)
        #expect(result.inputUsed["live_sample"] == true)
        #expect(result.inputUsed["capability"] == "temperature")
        #expect(result.error == nil)
        #expect(try await harness.runs(of: flow.id).isEmpty)
        await harness.runtime.stop()
    }

    @Test("testAction after only a Run now uses that synthetic run and says so")
    func syntheticOnly() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        let runID = try await harness.runtime.runFlow(flowID: flow.id)
        _ = try await finished(harness, flow, count: 1)
        let result = try await harness.runtime.testAction(flowID: flow.id, actionID: id(flow, "calc"))
        #expect(result.inputSource == .lastRunSynthetic(runID))
        await harness.runtime.stop()
    }

    @Test("testAction prefers an older real run over a newer Run now run")
    func prefersRealRun() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        await harness.setTemperature(75, from: 21.3)
        let real = try await harness.finishedRun(of: flow.id)
        _ = try await harness.runtime.runFlow(flowID: flow.id)
        _ = try await finished(harness, flow, count: 2)
        let result = try await harness.runtime.testAction(flowID: flow.id, actionID: id(flow, "calc"))
        #expect(result.inputSource == .lastRun(real.id))
        #expect(result.inputUsed["synthetic"] == nil)
        await harness.runtime.stop()
    }

    @Test("testAction of the trigger prefers an older real event over a newer Run now one")
    func triggerPrefersRealEvent() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        await harness.setTemperature(75, from: 21.3)
        let real = try await harness.finishedRun(of: flow.id)
        _ = try await harness.runtime.runFlow(flowID: flow.id)
        _ = try await finished(harness, flow, count: 2)
        let result = try await harness.runtime.testAction(flowID: flow.id, actionID: id(flow, "start"))
        #expect(result.inputSource == .lastRun(real.id))
        #expect(result.inputUsed["synthetic"] == nil)
        #expect(result.inputUsed["value"] == 75)
        #expect(result.output == result.inputUsed)
        await harness.runtime.stop()
    }

    @Test("testAction on Notify really shows the notification")
    func notifyEffect() async throws {
        let harness = try await started()
        let flow = try await harness.save(Flow(slug: "ping", name: "Ping", actions: [
            Action(slug: "start", type: .deviceEvent, name: "Start", config: Harness.deviceTrigger()),
            Action(slug: "tell", type: .notify, name: "Tell", config: ["title": "Hi {{ trigger.value }}"]),
        ], edges: [Edge(from: "start", to: "tell")]))
        let result = try await harness.runtime.testAction(
            flowID: flow.id, actionID: id(flow, "tell"), input: ["value": "there"]
        )
        #expect(result.error == nil)
        #expect(await harness.channel.sent.map(\.title) == ["Hi there"])
        #expect(try await harness.runs(of: flow.id).isEmpty)
        await harness.runtime.stop()
    }

    @Test("testAction of a trigger returns its input unchanged")
    func testTrigger() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        let result = try await harness.runtime.testAction(flowID: flow.id, actionID: id(flow, "start"), input: ["a": 1])
        #expect(result.output == ["a": 1])
        #expect(result.error == nil)
        await harness.runtime.stop()
    }

    @Test("testAction reports a stopped runtime, a missing Flow and a missing action as error results")
    func errors() async throws {
        let harness = try Harness()
        #expect(await harness.runtime.testAction(flowID: FlowID(), actionID: ActionID()).error?.code == "not_running")
        try await harness.start()
        #expect(await harness.runtime.testAction(flowID: FlowID(), actionID: ActionID()).error?
            .code == "flow_not_found")
        let flow = try await harness.save(labFlow())
        #expect(await harness.runtime.testAction(flowID: flow.id, actionID: ActionID()).error?
            .code == "action_not_found")
        await harness.runtime.stop()
    }
}

/// The Webhook, settings, retention, location and Flow list half of the UI API.
@Suite("AppRuntime UI data API", .timeLimit(.minutes(1)))
struct AppRuntimeUIDataTests {
    typealias Harness = RuntimeHarness

    private func labFlow() -> Flow {
        Flow(slug: "lab", name: "Lab", actions: [
            Action(slug: "start", type: .deviceEvent, name: "Start", config: Harness.deviceTrigger()),
            Action(slug: "calc", type: .transform, name: "Calc", config: ["template": ["ok": true]]),
        ], edges: [Edge(from: "start", to: "calc")])
    }

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        return harness
    }

    private func finished(_ harness: Harness, _ flow: Flow, count: Int) async throws {
        try await harness.waitUntil("\(count) finished runs") {
            let runs = try await harness.runs(of: flow.id)
            return runs.count == count && runs.allSatisfy { $0.status != .running }
        }
    }

    // MARK: - Webhook

    @Test("reconfigureWebhook restarts the listener on a new port and keeps the registrations")
    func reconfigureKeepsRegistrations() async throws {
        let harness = try await started()
        try await harness.save(Harness.flow("doorbell", trigger: .webhook, ["path": "ring"]))
        let before = await harness.runtime.status.webhook
        guard case let .listening(oldPort) = before else {
            await withKnownIssue("loopback listener could not bind: \(before)") { #expect(Bool(false)) }
            return
        }
        await harness.runtime.reconfigureWebhook(WebhookServerConfiguration(port: 0))
        let after = await harness.runtime.status.webhook
        guard case let .listening(newPort) = after else {
            Issue.record("expected a listening server, got \(after)")
            return
        }
        #expect(newPort != 0)
        #expect(oldPort != 0)
        #expect(await harness.runtime.status.registeredTriggers == ["webhook": 1])
        await harness.runtime.stop()
    }

    @Test("reconfigureWebhook with alwaysOn listens without a registration; without it the idle listener stays down")
    func reconfigureAlwaysOn() async throws {
        let harness = try await started()
        #expect(await harness.runtime.status.webhook == .stopped)
        await harness.runtime.reconfigureWebhook(WebhookServerConfiguration(port: 0))
        #expect(await harness.runtime.status.webhook == .stopped)
        await harness.runtime.reconfigureWebhook(WebhookServerConfiguration(port: 0, alwaysOn: true))
        if case .listening = await harness.runtime.status.webhook {} else {
            await withKnownIssue("loopback listener could not bind") { #expect(Bool(false)) }
        }
        await harness.runtime.stop()
    }

    @Test("reconfigureWebhook persists port, LAN and always-on; loadWebhookConfiguration reads them back")
    func webhookPersistence() async throws {
        let harness = try await started()
        let launch = await harness.runtime.loadWebhookConfiguration()
        #expect(launch.port == 0)
        #expect(!launch.bindLAN)
        await harness.runtime.reconfigureWebhook(WebhookServerConfiguration(port: 9123, bindLAN: true, alwaysOn: false))
        let loaded = await harness.runtime.loadWebhookConfiguration()
        #expect(loaded.port == 9123)
        #expect(loaded.bindLAN)
        #expect(!loaded.alwaysOn)
        #expect(loaded.maxBodyBytes == launch.maxBodyBytes)
        #expect(try await harness.runtime.setting("webhook.port") == 9123)
        await harness.runtime.stop()
    }

    // MARK: - Retention and settings

    @Test("pruneNow applies the stored retention and payloadBytes reports the stored size")
    func pruneAndBytes() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        _ = try await harness.runtime.runFlow(flowID: flow.id)
        _ = try await finished(harness, flow, count: 1)
        let bytes = try await harness.runtime.payloadBytes()
        #expect(bytes > 0)
        #expect(try await harness.runtime.pruneNow() == PruneResult(
            runsDeleted: 0, executionsDeleted: 0, remainingPayloadBytes: bytes
        ))
        await harness.clock.advance(by: 31 * 86400)
        let result = try await harness.runtime.pruneNow()
        #expect(result.runsDeleted == 1)
        #expect(result.remainingPayloadBytes == 0)
        #expect(try await harness.runtime.payloadBytes() == 0)
        await harness.runtime.stop()
    }

    @Test("settings passthroughs and the typed retention and concurrency settings")
    func settings() async throws {
        let harness = try await started()
        #expect(try await harness.runtime.setting("ui.sidebar") == nil)
        try await harness.runtime.setSetting("ui.sidebar", to: ["width": 240])
        #expect(try await harness.runtime.setting("ui.sidebar") == ["width": 240])
        #expect(try await harness.runtime.maxConcurrentRuns() == SettingsDefault.maxConcurrentRuns)
        try await harness.runtime.setMaxConcurrentRuns(4)
        try await harness.runtime.setRetentionDays(7)
        try await harness.runtime.setRetentionMaxBytes(1_000_000)
        #expect(try await harness.runtime.maxConcurrentRuns() == 4)
        #expect(try await harness.runtime.retentionDays() == 7)
        #expect(try await harness.runtime.retentionMaxBytes() == 1_000_000)
        await #expect(throws: AppRuntimeUIError.self) { try await harness.runtime.setRetentionDays(0) }
        await #expect(throws: AppRuntimeUIError.self) { try await harness.runtime.setMaxConcurrentRuns(-1) }
        await #expect(throws: AppRuntimeUIError.self) { try await harness.runtime.setRetentionMaxBytes(0) }
        #expect(try await harness.runtime.retentionDays() == 7)
        await harness.runtime.stop()
    }

    @Test("settings calls on a stopped runtime throw notRunning")
    func settingsStopped() async throws {
        let harness = try Harness()
        await #expect(throws: AppRuntimeError.notRunning) { try await harness.runtime.setting("a") }
        await #expect(throws: AppRuntimeError.notRunning) { try await harness.runtime.pruneNow() }
        await #expect(throws: AppRuntimeError.notRunning) { try await harness.runtime.payloadBytes() }
        await #expect(throws: AppRuntimeError.notRunning) { try await harness.runtime.setLocation(
            latitude: 1,
            longitude: 1
        ) }
    }

    @Test("setLocation stores and validates; clearLocation forgets")
    func location() async throws {
        let harness = try await started()
        #expect(try await harness.runtime.location() == nil)
        try await harness.runtime.setLocation(latitude: 41.9, longitude: -87.6)
        let place = try #require(try await harness.runtime.location())
        #expect(place.latitude == 41.9)
        #expect(place.longitude == -87.6)
        await #expect(throws: AppRuntimeUIError.self) {
            try await harness.runtime.setLocation(latitude: 91, longitude: 0)
        }
        await #expect(throws: AppRuntimeUIError.self) { try await harness.runtime.setLocation(
            latitude: 0,
            longitude: 181
        ) }
        await #expect(throws: AppRuntimeUIError.self) {
            try await harness.runtime.setLocation(latitude: .nan, longitude: 0)
        }
        #expect(try await harness.runtime.location()?.latitude == 41.9)
        try await harness.runtime.clearLocation()
        #expect(try await harness.runtime.location() == nil)
        #expect(await !(harness.runtime.validationContext().hasLocation))
        await harness.runtime.stop()
    }

    @Test("setLocation registers a solar schedule that was refused for want of a location")
    func locationRegistersSolar() async throws {
        let harness = try await started()
        try await harness.save(Flow(slug: "sun", name: "Sun", actions: [
            Action(slug: "at_sunset", type: .schedule, name: "At sunset", config: ["mode": "sunset"]),
        ]))
        #expect(await harness.runtime.status.triggerIssues.count == 1)
        #expect(await harness.runtime.status.registeredTriggers.isEmpty)
        try await harness.runtime.setLocation(latitude: 41.9, longitude: -87.6)
        #expect(await harness.runtime.status.triggerIssues.isEmpty)
        #expect(await harness.runtime.status.registeredTriggers == ["schedule": 1])
        await harness.runtime.stop()
    }

    // MARK: - Flow list

    @Test("createFlow makes an empty disabled Flow with a unique slug")
    func createFlow() async throws {
        let harness = try await started()
        let first = try await harness.runtime.createFlow(name: "Evening lights")
        let second = try await harness.runtime.createFlow(name: "Evening lights")
        let blank = try await harness.runtime.createFlow(name: "   ")
        #expect(first.slug == "evening_lights")
        #expect(second.slug == "evening_lights_2")
        #expect(blank.name == "Untitled Flow")
        #expect(!first.enabled)
        #expect(first.actions.isEmpty)
        #expect(first.version == 1)
        let stored = try #require(try await harness.runtime.flowRepository?.flow(id: first.id))
        #expect(stored == first)
        let status = await harness.runtime.status
        #expect(status.flowCount == 3)
        #expect(status.enabledFlowCount == 0)
        await harness.runtime.stop()
    }

    @Test("deleteFlow removes the Flow, its runs and its triggers")
    func deleteFlow() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        #expect(await harness.runtime.status.registeredTriggers == ["device_event": 1])
        _ = try await harness.runtime.runFlow(flowID: flow.id)
        _ = try await finished(harness, flow, count: 1)
        try await harness.runtime.deleteFlow(id: flow.id)
        #expect(try await harness.runtime.flowRepository?.flow(id: flow.id) == nil)
        #expect(try await harness.runs(of: flow.id).isEmpty)
        let status = await harness.runtime.status
        #expect(status.flowCount == 0)
        #expect(status.registeredTriggers.isEmpty)
        await #expect(throws: AppRuntimeError.flowNotFound(flow.id)) {
            try await harness.runtime.deleteFlow(id: flow.id)
        }
        await harness.runtime.stop()
    }

    @Test("duplicateFlow copies into a disabled Flow with fresh ids and a unique slug")
    func duplicateFlow() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        let copy = try await harness.runtime.duplicateFlow(id: flow.id)
        let again = try await harness.runtime.duplicateFlow(id: flow.id)
        #expect(copy.name == "Copy of Lab")
        #expect(copy.slug == "copy_of_lab")
        #expect(again.slug == "copy_of_lab_2")
        #expect(copy.id != flow.id)
        #expect(!copy.enabled)
        #expect(copy.version == 1)
        #expect(copy.actions.map(\.slug) == flow.actions.map(\.slug))
        #expect(Set(copy.actions.map(\.id)).isDisjoint(with: flow.actions.map(\.id)))
        #expect(copy.edges == flow.edges)
        #expect(await harness.runtime.status.registeredTriggers == ["device_event": 1])
        await harness.runtime.stop()
    }

    @Test("renameFlow changes the name only and bumps the version")
    func renameFlow() async throws {
        let harness = try await started()
        let flow = try await harness.save(labFlow())
        let renamed = try await harness.runtime.renameFlow(id: flow.id, name: "  Night lights ")
        #expect(renamed.name == "Night lights")
        #expect(renamed.slug == flow.slug)
        #expect(renamed.version == flow.version + 1)
        #expect(await harness.runtime.status.registeredTriggers == ["device_event": 1])
        await #expect(throws: AppRuntimeUIError.self) { try await harness.runtime.renameFlow(id: flow.id, name: " ") }
        let missing = FlowID()
        await #expect(throws: AppRuntimeError.flowNotFound(missing)) {
            try await harness.runtime.renameFlow(id: missing, name: "x")
        }
        await harness.runtime.stop()
    }
}
