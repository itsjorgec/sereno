// HomesModelTests — the selected home against a two-home runtime (D-157, D-158, D-159, D-161; ADR 0041 §2–§6):
// what the Flows list, Devices and the inspector's pickers show, where new Flows go, cross-home navigation, and
// "Duplicate to home…" end to end, including a fresh Webhook secret for the copy (H7).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Homes in the window (ADR 0041)", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HomesModelTests {
    typealias Fixture = HomesFixtures

    @Test("the picker shows with two homes; the primary is selected; Flows, devices and new Flows follow it")
    func scoping() async throws {
        let runtime = try await Fixture.runtime()
        let inA = try await Fixture.save(
            Fixture.flow("lights", name: "Lights", lamp: Fixture.lampA),
            in: Fixture.homeA,
            runtime
        )
        let inBeach = try await Fixture.save(
            Fixture.flow("lights", name: "Lights", lamp: Fixture.lampB),
            in: Fixture.beach,
            runtime
        )
        let model = try await Fixture.model(runtime)
        #expect(model.showsHomePicker)
        #expect(model.selectedHomeID == Fixture.homeA)
        #expect(model.homes.map(\.name) == ["Beach House", "Home A"])
        #expect(model.visibleFlows.map(\.id) == [inA.id], "the same slug lives in both homes")
        model.reconcileHomeScope()
        #expect(model.devicesModel.homeScope == Fixture.homeA)

        model.selectHome(Fixture.beach)
        #expect(model.visibleFlows.map(\.id) == [inBeach.id])
        model.reconcileHomeScope()
        #expect(model.openFlowID != inA.id, "a Flow of the other home does not stay open")
        #expect(model.devicesModel.homeScope == Fixture.beach)
        try await UITest.waitUntil("selection stored") { await runtime.selectedHome() == Fixture.beach }

        let created = try #require(await model.createFlow())
        #expect(created.homeID == Fixture.beach)
        #expect(created.slug == "untitled_flow")
        model.selectHome(Fixture.homeA)
        let other = try #require(await model.createFlow())
        #expect(other.homeID == Fixture.homeA)
        #expect(other.slug == "untitled_flow", "slugs are unique per home")
        await model.stop()
        await runtime.stop()
    }

    @Test("the Dashboards list follows the home picker at once (D-160)")
    func dashboardsFollowThePicker() async throws {
        let runtime = try await Fixture.runtime()
        let model = try await Fixture.model(runtime)
        let list = model.dashboardListModel()
        for (slug, home) in [("in_a", Fixture.homeA), ("in_beach", Fixture.beach)] as [(Slug, HomeID)] {
            var dashboard = Dashboard.makeEmpty(slug: slug, name: slug.rawValue)
            dashboard.homeID = home
            try await list.store.save(dashboard)
        }
        await list.load()
        #expect(list.selectedHome == Fixture.homeA)
        #expect(list.summaries.contains { $0.slug == "in_a" })
        #expect(!list.summaries.contains { $0.slug == "in_beach" })

        model.selectHome(Fixture.beach)
        model.reconcileHomeScope()
        try await UITest.waitUntil("list follows") { list.summaries.contains { $0.slug == "in_beach" } }
        #expect(list.selectedHome == Fixture.beach)
        #expect(!list.summaries.contains { $0.slug == "in_a" })
        await model.stop()
        await runtime.stop()
    }

    @Test("an open dashboard of another home switches the selection; switching away goes back to the list")
    func openDashboardFollowsHome() async throws {
        let runtime = try await Fixture.runtime()
        let model = try await Fixture.model(runtime)
        let list = model.dashboardListModel()
        var beachy = Dashboard.makeEmpty(slug: "beachy", name: "Beachy")
        beachy.homeID = Fixture.beach
        try await list.store.save(beachy)
        let everywhere = Dashboard.makeEmpty(slug: "everywhere", name: "Everywhere")
        try await list.store.save(everywhere)
        #expect(model.selectedHomeID == Fixture.homeA)

        // Opened by Back, a restored last dashboard or an import into Beach House: the window shows Beach House.
        model.openDashboard("beachy")
        await model.dashboardModel().activate(slug: "beachy")
        model.revealOpenDashboardHome()
        #expect(model.selectedHomeID == Fixture.beach)
        model.reconcileHomeScope()
        #expect(model.dashboardRoute == .open("beachy"))

        // The picker moves to Home A: the Beach House dashboard closes.
        model.selectHome(Fixture.homeA)
        model.reconcileHomeScope()
        #expect(model.dashboardRoute == .list)

        // An All-homes dashboard stays open whatever home is shown.
        model.openDashboard("everywhere")
        await model.dashboardModel().activate(slug: "everywhere")
        model.revealOpenDashboardHome()
        #expect(model.selectedHomeID == Fixture.homeA)
        model.selectHome(Fixture.beach)
        model.reconcileHomeScope()
        #expect(model.dashboardRoute == .open("everywhere"))
        model.dashboardModel().deactivate()
        await model.stop()
        await runtime.stop()
    }

    @Test("opening a Flow of another home switches the selection first (runs, Back, notifications)")
    func openSwitches() async throws {
        let runtime = try await Fixture.runtime()
        _ = try await Fixture.save(Fixture.flow("a_flow", name: "A Flow"), in: Fixture.homeA, runtime)
        let inBeach = try await Fixture.save(Fixture.flow("deck", name: "Deck"), in: Fixture.beach, runtime)
        let model = try await Fixture.model(runtime)
        #expect(model.selectedHomeID == Fixture.homeA)
        model.showRun(RunID(), of: inBeach.id)
        #expect(model.selectedHomeID == Fixture.beach)
        #expect(model.openFlowID == inBeach.id)
        #expect(model.homeLine(for: inBeach) == "Home · Beach House")
        await model.stop()
        await runtime.stop()
    }

    @Test("Devices lists the selected home's devices; a device page of the other home closes")
    func devices() async throws {
        let runtime = try await Fixture.runtime()
        let model = try await Fixture.model(runtime)
        let devices = model.devicesModel
        devices.start()
        try await UITest.waitUntil("devices") { devices.devices.count == Fixture.devices.count }
        model.reconcileHomeScope()
        #expect(devices.homeDevices.map(\.id) == [Fixture.lampA.id])
        devices.open(Fixture.lampA.id)
        model.selectHome(Fixture.beach)
        model.reconcileHomeScope()
        #expect(devices.openedID == nil)
        #expect(Set(devices.visibleDevices.map(\.id)) == [Fixture.lampB.id, Fixture.porchB.id, Fixture.deckB.id])
        devices.stop()
        await model.stop()
        await runtime.stop()
    }

    @Test("the inspector offers the Flow's home's devices, plus a foreign device the Flow already names")
    func inspectorDevices() async throws {
        let runtime = try await Fixture.runtime()
        let flow = try await Fixture.save(
            Fixture.flow("mixed", name: "Mixed", lamp: Fixture.lampB),
            in: Fixture.homeA,
            runtime
        )
        let data = InspectorData(coalesce: .zero)
        let task = Task { await data.load(runtime: runtime, flow: flow) }
        try await UITest.waitUntil("devices") { !data.devices.isEmpty }
        #expect(Set(data.devices.map(\.id)) == [Fixture.lampA.id, Fixture.lampB.id])
        task.cancel()
        await runtime.stop()
    }

    @Test("a step naming a device of another home shows D-161's warning")
    func otherHomeWarning() async throws {
        let runtime = try await Fixture.runtime()
        let flow = try await Fixture.save(
            Fixture.flow("mixed", name: "Mixed", lamp: Fixture.lampB),
            in: Fixture.homeA,
            runtime
        )
        let model = try await Fixture.model(runtime)
        model.open(flow.id)
        let document = try #require(model.document)
        try await UITest.waitUntil("validated") { document.issues.contains { $0.code == .deviceInOtherHome } }
        let issue = try #require(document.issues.first { $0.code == .deviceInOtherHome })
        #expect(issue.message == "This device is in Beach House, not in this Flow's home. It still works; pick a "
            + "device in Home A to fix it.")
        await model.stop()
        await runtime.stop()
    }

    @Test("Duplicate to home: exact device match pre-picked, new Webhook path, missing target flagged, saved disabled")
    func duplicate() async throws {
        let runtime = try await Fixture.runtime()
        var source = Fixture.flow("porch", name: "Porch", lamp: Fixture.lampA, webhookPath: "porch", sendTo: "notify")
        source.enabled = true
        source = try await Fixture.save(source, in: Fixture.homeA, runtime)
        _ = try await Fixture.save(Fixture.flow("notify", name: "Notify"), in: Fixture.homeA, runtime)
        let model = try await Fixture.model(runtime)
        #expect(model.canDuplicateToHome(source.id))
        #expect(model.duplicateTargets(for: source.id).map(\.id) == [Fixture.beach])
        model.continueDuplicate(source.id, to: Fixture.beach)
        let request = try #require(model.pendingDuplicate)
        #expect(model.isNavigationBlocked)
        let importModel = try #require(await model.makeDuplicateModel(for: request))
        let plan = try #require(importModel.flowPlan)
        let duplicate = try #require(plan.duplicate)
        #expect(plan.deviceRows.count == 1)
        #expect(plan.deviceRows[0].selection == Fixture.lampB.id, "same type, room and name")
        #expect(plan.deviceRows[0].candidates.allSatisfy { $0.home?.id == Fixture.beach })
        #expect(duplicate.paths.map(\.path) == ["porch-beach_house"])
        #expect(duplicate.missingTargets == ["notify"])
        #expect(plan.conflict == nil)
        #expect(!plan.blocked)

        importModel.setWebhookPath("porch", for: "hook")
        #expect(importModel.flowPlan?.blocked == true, "the source's path is taken in every home")
        importModel.setWebhookPath("porch-beach_house", for: "hook")

        let saved = try #require(await importModel.perform())
        #expect(saved.homeID == Fixture.beach)
        #expect(!saved.enabled)
        #expect(saved.slug == "porch")
        #expect(saved.id != source.id)
        #expect(saved.action("hook")?.config["path"] == "porch-beach_house")
        #expect(saved.action("lamp")?.config["device_id"] == .string(Fixture.lampB.id.rawValue))
        #expect(model.selectedHomeID == Fixture.beach)
        #expect(model.openFlowID == saved.id)
        #expect(model.pendingDuplicate == nil)

        // H7: the copy's Webhook gets its own generated secret, never the source's.
        _ = try await runtime.setEnabled(flowID: saved.id, enabled: true)
        let store = try #require(await runtime.secretStore)
        try await UITest.waitUntil("both webhook secrets generated") {
            try await store.names().filter { $0.hasPrefix("webhook.porch.hook") }.count == 2
        }
        let generated = try await store.names().filter { $0.hasPrefix("webhook.porch.hook") }
        #expect(Set(generated).count == 2, "source and copy each have their own secret")
        await model.stop()
        await runtime.stop()
    }

    @Test("Duplicate to home: no exact match leaves the row unpicked; the same slug offers Replace or a copy")
    func duplicateAmbiguous() async throws {
        let runtime = try await Fixture.runtime()
        let source = try await Fixture.save(
            Fixture.flow("lamp", name: "Lamp", lamp: Fixture.lampA),
            in: Fixture.homeA,
            runtime
        )
        _ = try await Fixture.save(Fixture.flow("lamp", name: "Lamp"), in: Fixture.beach, runtime)
        let model = try await Fixture.model(runtime)
        let importModel = try #require(await model.makeDuplicateModel(
            for: DuplicateRequest(flowID: source.id, home: Fixture.beach)
        ))
        let plan = try #require(importModel.flowPlan)
        #expect(plan.conflict != nil)
        #expect(plan.resolution == .copy)
        let saved = try #require(await importModel.perform())
        #expect(saved.slug == "lamp_2")
        #expect(saved.homeID == Fixture.beach)
        await model.stop()
        await runtime.stop()
    }

    @Test("Duplicate to home is hidden with one home")
    func duplicateHiddenWithOneHome() async throws {
        let runtime = try await Fixture.runtime(homes: [Fixture.homes[0]], devices: [Fixture.lampA])
        let source = try await Fixture.save(Fixture.flow("lamp", name: "Lamp"), in: Fixture.homeA, runtime)
        let model = try await Fixture.model(runtime)
        #expect(!model.showsHomePicker)
        #expect(!model.canDuplicateToHome(source.id))
        #expect(model.homeLine(for: source) == nil)
        #expect(model.homeScope == nil)
        await model.stop()
        await runtime.stop()
    }

    @Test("a device-only exact match needs room and name too: another light in the room is not pre-picked")
    func exactMatchRule() {
        let ref = FlowDocument.DeviceRef(type: "light", capabilities: ["on_off"], hint: "")
        let candidates = [Fixture.lampB, Fixture.porchB]
        let row = ImportDeviceRow(ref: "lamp", device: ref, devices: candidates, source: Fixture.lampA)
        #expect(row.selection == Fixture.lampB.id)
        let renamed = ImportDeviceRow(ref: "lamp", device: ref, devices: [Fixture.porchB], source: Fixture.lampA)
        #expect(renamed.selection == nil)
        #expect(renamed.candidates.first?.id == Fixture.porchB.id, "still ranked first by type")
    }
}
