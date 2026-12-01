// HomesRuntimeTests — the runtime over the two-home fixture (`Fixtures/devices.json`: "Home A" with the 19 sample
// devices, "Beach House", shared, with its own "Living Room Lamp" and "Deck Motion"). ADR 0041 wave 3.

import DeviceKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("AppRuntime homes (ADR 0041)")
struct HomesRuntimeTests {
    typealias Harness = RuntimeHarness

    static let homeA = HomeID("0A000000-0000-4000-8000-00000000000A")
    static let beach = HomeID("0B000000-0000-4000-8000-00000000000B")
    static let lampA = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291"
    static let lampB = "homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B1:00000043-0000-1000-8000-0026BB765291"
    static let motionA = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000007:00000085-0000-1000-8000-0026BB765291"
    static let deckB = "homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B2:00000085-0000-1000-8000-0026BB765291"

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        try await harness.waitUntil("homes cached") {
            await harness.runtime.status.homes.count == 2
        }
        return harness
    }

    private func homes(_ harness: Harness) async throws -> HomeRepository {
        try HomeRepository(database: #require(await harness.runtime.database))
    }

    private func motionFlow(_ slug: Slug, device: String) -> Flow {
        Flow(slug: slug, name: slug.rawValue, actions: [
            Action(slug: "start", type: .deviceEvent, name: "Start", config: [
                "device_id": .string(device), "capability": "motion", "condition": "changed",
            ]),
            Action(slug: "echo", type: .transform, name: "Echo", config: ["template": ["ok": true]]),
        ], edges: [Edge(from: "start", to: "echo")], returnAction: "echo")
    }

    @Test("the hub's homes are cached and the status breaks counts down per home; diagnostics carry a count only")
    func cacheAndStatus() async throws {
        let harness = try await started()
        let cached = try await homes(harness).homes()
        #expect(cached.map(\.name) == ["Beach House", "Home A"])
        #expect(cached.first { $0.id == Self.homeA }?.isPrimary == true)
        _ = try await harness.save(motionFlow("deck", device: Self.deckB))
        let status = await harness.runtime.status
        let beach = try #require(status.homes.first { $0.id == Self.beach })
        #expect(beach.isAdministrator == false)
        #expect(beach.deviceCount == 2)
        #expect(beach.flowCount == 1)
        #expect(beach.enabledFlowCount == 1)
        #expect(status.homes.first { $0.id == Self.homeA }?.isSelected == true)
        #expect(status.deviceCount == 21, "totals stay all homes")
        #expect(status.consoleLines.contains("homes count=2"))
        let diagnostics = await harness.runtime.diagnosticsReport(app: AppRuntimeExportTests.app)
        let report = try #require(String(bytes: diagnostics.encoded(), encoding: .utf8))
        #expect(report.contains("\"home_count\":2") || report.contains("\"home_count\" : 2"))
        #expect(!report.contains("Beach House"))
        #expect(!report.contains(Self.beach.rawValue))
        await harness.runtime.stop()
    }

    @Test("devices_cache rows carry their home")
    func deviceCacheHome() async throws {
        let harness = try await started()
        let log = try #require(await harness.runtime.deviceLog)
        try await harness.waitUntil("Beach House lamp cached with its home") {
            try await log.devices().first { $0.id == Self.lampB }?.homeID == Self.beach
        }
        await harness.runtime.stop()
    }

    @Test("a saved Flow without a home is assigned by its devices; an \"any\" Flow narrows to the primary home")
    func assignment() async throws {
        let harness = try await started()
        let deck = try await harness.save(motionFlow("deck", device: Self.deckB))
        let any = try await harness.save(motionFlow("anywhere", device: "any"))
        let flows = try #require(await harness.runtime.flowRepository)
        #expect(try await flows.flow(id: deck.id)?.homeID == Self.beach)
        #expect(try await flows.flow(id: any.id)?.homeID == Self.homeA)
        let notice = try #require(await harness.runtime.homeAssignmentNotice())
        #expect(notice.narrowed == [any.id])
        try await harness.runtime.dismissHomeAssignmentNotice()
        #expect(await harness.runtime.homeAssignmentNotice() == nil)
        await harness.runtime.stop()
    }

    @Test("an \"any\" trigger in Home A does not fire for a Beach House device")
    func anyIsPerHome() async throws {
        let harness = try await started()
        let any = try await harness.save(motionFlow("anywhere", device: "any"))
        try await harness.waitUntil("assigned") {
            try await #require(await harness.runtime.flowRepository).flow(id: any.id)?.homeID == Self.homeA
        }
        try await harness.backend.simulate(.stateChanged(
            device: #require(DeviceID(rawValue: Self.deckB)), capability: .motion, value: true,
            previous: false, at: Harness.t0
        ))
        try await harness.backend.simulate(.stateChanged(
            device: #require(DeviceID(rawValue: Self.motionA)), capability: .motion, value: true,
            previous: false, at: Harness.t0
        ))
        _ = try await harness.finishedRun(of: any.id)
        let runs = try await harness.runs(of: any.id)
        #expect(runs.count == 1)
        await harness.runtime.stop()
    }

    @Test("Send to Flow resolves the same slug inside the caller's home only")
    func sendToFlowPerHome() async throws {
        let harness = try await started()
        let flows = try #require(await harness.runtime.flowRepository)
        func child(_ home: HomeID, _ marker: String) async throws -> Flow {
            var flow = Harness.flow("notify_all", trigger: .webhook, ["path": .string("n-\(marker)")])
            flow.actions[1].config = ["template": ["home": .string(marker)]]
            flow.homeID = home
            flow.enabled = false
            return try await harness.save(flow)
        }
        let childA = try await child(Self.homeA, "a")
        let childB = try await child(Self.beach, "b")
        var caller = Flow(slug: "deck", name: "deck", enabled: false, actions: [
            Action(slug: "start", type: .deviceEvent, name: "Start", config: [
                "device_id": .string(Self.deckB), "capability": "motion", "condition": "changed",
            ]),
            Action(slug: "call", type: .sendToFlow, name: "Call", config: [
                "target_flow": "notify_all", "mode": "wait", "payload": [:],
            ]),
        ], edges: [Edge(from: "start", to: "call")], returnAction: "call")
        caller.homeID = Self.beach
        caller = try await harness.save(caller)
        #expect(try await flows.flow(slug: "notify_all", in: Self.beach)?.id == childB.id)
        _ = try await harness.runtime.runFlow(flowID: caller.id)
        let run = try await harness.finishedRun(of: caller.id)
        #expect(run.status == .succeeded)
        #expect(try await harness.runs(of: childB.id).count == 1)
        #expect(try await harness.runs(of: childA.id).isEmpty)
        await harness.runtime.stop()
    }

    @Test("the same Flow slug in two homes gets two webhook secrets; the older Flow keeps the plain name")
    func webhookSecretPerHome() async throws {
        let harness = try await started()
        var first = Harness.flow("doorbell", trigger: .webhook, ["path": "ring"])
        first.homeID = Self.homeA
        first = try await harness.save(first)
        await harness.clock.advance(by: 1)
        var second = Harness.flow("doorbell", trigger: .webhook, ["path": "ring-beach"])
        second.homeID = Self.beach
        second = try await harness.save(second)
        await harness.runtime.apply(flow: first)
        let names = try await harness.secrets.names()
        #expect(names.contains("webhook.doorbell.start"))
        let scoped = "webhook.doorbell.start." + AppRuntime.homeKey(Self.beach)
        #expect(names.contains(scoped))
        #expect(!scoped.contains("Beach"))
        await harness.runtime.stop()
    }

    @Test("turning on a Flow whose webhook path another home's Flow uses is refused; validation says so")
    func webhookPathAcrossHomes() async throws {
        let harness = try await started()
        var first = Harness.flow("doorbell", trigger: .webhook, ["path": "ring"])
        first.homeID = Self.homeA
        first.enabled = false
        first = try await harness.save(first)
        var second = Harness.flow("bell", trigger: .webhook, ["path": "ring"])
        second.homeID = Self.beach
        second.enabled = false
        second = try await harness.save(second)
        await #expect(throws: AppRuntimeUIError.webhookPathTaken("ring")) {
            try await harness.runtime.setEnabled(flowID: second.id, enabled: true)
        }
        let context = await harness.runtime.validationContext(for: second)
        #expect(second.validate(context: context).contains { $0.code == .webhookPathTaken })
        #expect(context.flowSlugs.isEmpty, "Home A's doorbell is not a Send to Flow target from Beach House")
        await harness.runtime.stop()
    }

    @Test("a home gone from HomeKit is marked removed and its Flows keep running; its return clears the mark")
    func removedHome() async throws {
        let harness = try await started()
        let deck = try await harness.save(motionFlow("deck", device: Self.deckB))
        await harness.backend.removeHome(Self.beach)
        let repository = try await homes(harness)
        try await harness.waitUntil("Beach House marked removed") {
            try await repository.home(Self.beach)?.removedAt != nil
        }
        let flows = try #require(await harness.runtime.flowRepository)
        #expect(try await flows.flow(id: deck.id)?.enabled == true)
        #expect(await harness.runtime.status.homes.first { $0.id == Self.beach }?.isRemoved == true)
        await harness.backend.setHomes(SimulatedBackend.sampleHomes)
        try await harness.waitUntil("Beach House back") {
            try await repository.home(Self.beach)?.removedAt == nil
        }
        await harness.runtime.stop()
    }

    @Test("new and imported Flows go to the selected home with slugs unique per home")
    func newFlowsUseSelectedHome() async throws {
        let harness = try await started()
        let inA = try await harness.runtime.createFlow(name: "Evening")
        #expect(inA.homeID == Self.homeA)
        try await harness.runtime.selectHome(Self.beach)
        let inB = try await harness.runtime.createFlow(name: "Evening")
        #expect(inB.homeID == Self.beach)
        #expect(inB.slug == inA.slug, "slugs are unique per home")
        let imported = try await harness.runtime.importFlow(Flow(slug: "evening", name: "Evening"), replacing: nil)
        #expect(imported.homeID == Self.beach)
        #expect(imported.slug == "evening_2")
        await harness.runtime.stop()
    }

    @Test("Notify adds the home name as the subtitle with two homes; flow.home renders in Test")
    func notifySubtitle() async throws {
        let harness = try await started()
        var flow = Flow(slug: "deck", name: "Deck", enabled: false, actions: [
            Action(slug: "start", type: .deviceEvent, name: "Start", config: [
                "device_id": .string(Self.deckB), "capability": "motion", "condition": "changed",
            ]),
            Action(slug: "tell", type: .notify, name: "Tell", config: [
                "channel": "macos", "title": "{{ flow.home }}", "body": "{{ flow.home_id }}",
            ]),
        ], edges: [Edge(from: "start", to: "tell")])
        flow.homeID = Self.beach
        flow = try await harness.save(flow)
        let action = try #require(flow.action("tell"))
        let result = await harness.runtime.testAction(flowID: flow.id, actionID: action.id, input: [:])
        #expect(result.error == nil)
        let sent = try #require(await harness.channel.sent.last)
        #expect(sent.subtitle == "Beach House")
        #expect(sent.title == "Beach House")
        #expect(sent.body == Self.beach.rawValue)
        await harness.runtime.stop()
    }

    @Test("a live device sample for \"any\" stays in the Flow's home and carries the device's home")
    func samplesPerHome() async throws {
        let harness = try await started()
        var flow = motionFlow("deck", device: "any")
        flow.homeID = Self.beach
        flow.enabled = false
        flow = try await harness.save(flow)
        let action = try #require(flow.action("start"))
        let result = await harness.runtime.testAction(flowID: flow.id, actionID: action.id)
        #expect(result.inputSource == .liveSample)
        #expect(result.inputUsed["device"]?["id"] == .string(Self.deckB))
        #expect(result.inputUsed["device"]?["home"] == "Beach House")
        await harness.runtime.stop()
    }

    @Test("dashboards keep their home on save and list per home")
    func dashboardsPerHome() async throws {
        let harness = try await started()
        var beach = Dashboard(slug: "beach", name: "Beach", panels: [])
        beach.homeID = Self.beach
        try await harness.runtime.saveDashboard(beach)
        try await harness.runtime.saveDashboard(Dashboard(slug: "all", name: "All", panels: []))
        #expect(try await harness.runtime.loadDashboard(slug: "beach")?.homeID == Self.beach)
        #expect(try await harness.runtime.dashboards(home: Self.homeA).map(\.slug) == ["all"])
        #expect(try await harness.runtime.dashboards(home: Self.beach).map(\.slug) == ["all", "beach"])
        #expect(try await harness.runtime.dashboards().first { $0.slug == "beach" }?.homeID == Self.beach)
        await harness.runtime.stop()
    }

    @Test("a home's own location drives its solar schedules; others use Settings › General")
    func solarLocationPerHome() async throws {
        let harness = try await started()
        try await harness.runtime.setLocation(latitude: 41.9, longitude: -87.6)
        try await harness.runtime.setHomeLocation(Self.beach, (latitude: -33.9, longitude: 151.2))
        let database = try #require(await harness.runtime.database)
        let own = await HomeLocationProvider(database: database, home: Self.beach).location()
        let global = await HomeLocationProvider(database: database, home: Self.homeA).location()
        #expect(own == ScheduleLocation(latitude: -33.9, longitude: 151.2))
        #expect(global == ScheduleLocation(latitude: 41.9, longitude: -87.6))
        await harness.runtime.stop()
    }
}

@Suite("Mac approval subtitle with homes (ADR 0041 open question 6)")
struct ApprovalHomeSubtitleTests {
    @Test("the home name follows the Flow name in the Mac subtitle; none without it")
    func subtitle() {
        let channel = ApprovalChannelRecord(slug: "mac", kind: .mac, name: "This Mac")
        var question = ApprovalQuestion(
            approvalID: UUID(), token: "t", title: "Open the gate?", body: nil,
            labels: MacApprovalNotification.defaultLabels, flowName: "Gate", channel: channel,
            requestedAt: Date(), expiresAt: Date().addingTimeInterval(60), onTimeout: .denied, responders: []
        )
        #expect(ApprovalWording.macSubtitle(question) == "Gate")
        question.homeName = "Beach House"
        #expect(ApprovalWording.macSubtitle(question) == "Gate · Beach House")
        question.title = nil
        #expect(ApprovalWording.macSubtitle(question) == "Beach House")
    }
}
