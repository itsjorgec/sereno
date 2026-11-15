// A Flow's slug follows its name while it is auto-derived and unreferenced (D-128): the pure rule, the open
// document (one undo entry), the sidebar rename and the one-time repair of `untitled_flow`.

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Flow slug follows the name")
@MainActor
struct FlowSlugFollowsNameTests {
    private func sender(named name: String, slug: Slug, targeting target: String) -> Flow {
        Flow(slug: slug, name: name, actions: [
            Action(slug: "go", type: .sendToFlow, name: "Go", config: ["target_flow": .string(target)]),
        ])
    }

    @Test("a rename re-derives an auto-derived slug and keeps it unique")
    func rederives() {
        let flow = Flow(slug: "untitled_flow", name: "Untitled Flow")
        let other = Flow(slug: "isp_power_cycle", name: "Other")
        let renamed = FlowListing.renamed(flow, to: "ISP Power Cycle", among: [other])
        #expect(renamed.name == "ISP Power Cycle")
        #expect(renamed.slug == "isp_power_cycle_2")
        #expect(FlowListing.renamed(flow, to: "ISP Power Cycle", among: []).slug == "isp_power_cycle")
        let numbered = Flow(slug: "untitled_flow_3", name: "Untitled Flow")
        #expect(FlowListing.renamed(numbered, to: "Night", among: []).slug == "night")
    }

    @Test("a blank name derives as Untitled Flow and back, never action")
    func blankName() {
        let flow = Flow(slug: "night", name: "Night")
        let blank = FlowListing.renamed(flow, to: "", among: [])
        #expect(blank.slug == "untitled_flow")
        #expect(FlowListing.renamed(blank, to: "Day", among: []).slug == "day")
    }

    @Test("a slug a Send to Flow action targets stays, and the settings page says who")
    func referencedStays() {
        let target = Flow(slug: "untitled_flow", name: "Untitled Flow")
        let caller = sender(named: "Caller", slug: "caller", targeting: "untitled_flow")
        let renamed = FlowListing.renamed(target, to: "Night", among: [caller])
        #expect(renamed.slug == "untitled_flow")
        #expect(renamed.name == "Night")
        #expect(FlowListing.slugNote(for: renamed, among: [caller]) == "Slug kept: referenced by Caller")
        #expect(FlowListing.slugNote(for: target, among: [caller]) == nil)
        // The open Flow's own actions count too.
        let selfSender = sender(named: "Loop", slug: "loop", targeting: "loop")
        #expect(FlowListing.renamed(selfSender, to: "Round", among: []).slug == "loop")
    }

    @Test("a hand-set slug stays, and so does one whose webhook secret is named after it")
    func handSetAndWebhook() {
        let handSet = Flow(slug: "mine", name: "Evening")
        #expect(FlowListing.renamed(handSet, to: "Night", among: []).slug == "mine")
        #expect(FlowListing.slugNote(for: handSet, among: []) == nil)
        let hook = Flow(slug: "hook", name: "Hook", actions: [Action(slug: "in", type: .webhook, name: "In")])
        #expect(FlowListing.renamed(hook, to: "Doorbell", among: []).slug == "hook")
        #expect(FlowListing.slugNote(for: Flow(slug: "hook", name: "Doorbell", actions: hook.actions), among: [])
            == "Slug kept: a webhook secret is named after it")
        let named = Flow(slug: "hook", name: "Hook", actions: [
            Action(slug: "in", type: .webhook, name: "In", config: ["secret": "my_secret"]),
        ])
        #expect(FlowListing.renamed(named, to: "Doorbell", among: []).slug == "doorbell")
    }

    @Test("the repair re-derives untitled_flow slugs, keeps referenced ones and never collides")
    func repair() {
        let first = Flow(slug: "untitled_flow", name: "ISP Power Cycle")
        let second = Flow(slug: "untitled_flow_2", name: "ISP Power Cycle")
        let untouched = Flow(slug: "untitled_flow_3", name: "Untitled Flow")
        let referenced = Flow(slug: "untitled_flow_4", name: "Lamp")
        let caller = sender(named: "Caller", slug: "caller", targeting: "untitled_flow_4")
        let repaired = FlowListing.repairedFlows([first, second, untouched, referenced, caller])
        #expect(repaired.map(\.id) == [first.id, second.id])
        #expect(repaired.map(\.slug) == ["isp_power_cycle", "isp_power_cycle_2"])
        #expect(FlowListing.needsSlugRepair(untouched) == false)
        #expect(FlowListing.needsSlugRepair(Flow(slug: "evening", name: "Night")) == false)
    }

    @Test("renaming the open Flow moves the slug in the same undo entry")
    func documentRename() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let model = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        let flow = try #require(await model.createFlow())
        let document = try #require(model.document)
        document.setFlowName("ISP Power Cycle")
        document.endCoalescing()
        #expect(document.flow.slug == "isp_power_cycle")
        #expect(document.slugNote == nil)
        document.performUndo()
        #expect(document.flow.name == "Untitled Flow")
        #expect(document.flow.slug == "untitled_flow")
        #expect(document.flow.id == flow.id)
        await model.stop()
        await runtime.stop()
    }

    @Test("a Send to Flow target keeps working after the referencing Flow is renamed")
    func renamingTheReferrer() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        let target = try await repository.save(Flow(slug: "untitled_flow", name: "Untitled Flow"), at: UITest.t0)
        let caller = try await repository.save(
            sender(named: "Untitled Flow", slug: "untitled_flow_2", targeting: "untitled_flow"), at: UITest.t0
        )
        let model = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        await model.renameFlow(caller.id, to: "Dispatcher")
        #expect(try await repository.flow(id: caller.id)?.slug == "dispatcher")
        // The target is referenced by the (renamed) caller, so renaming it keeps its slug.
        await model.renameFlow(target.id, to: "Night")
        #expect(try await repository.flow(id: target.id)?.slug == "untitled_flow")
        let stored = try #require(try await repository.flow(id: caller.id))
        #expect(stored.actions.first?.config["target_flow"]?.stringValue == "untitled_flow")
        #expect(model.flow(target.id)
            .flatMap { FlowListing.slugNote(for: $0, among: model.otherFlows(than: target.id)) }
            == "Slug kept: referenced by Dispatcher")
        await model.stop()
        await runtime.stop()
    }

    @Test("the repair pass saves the Flows it re-derives and logs nothing else")
    func repairPass() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        let isp = try await repository.save(Flow(slug: "untitled_flow", name: "ISP Power Cycle"), at: UITest.t0)
        let lamp = try await repository.save(Flow(slug: "untitled_flow_2", name: "Lamp"), at: UITest.t0)
        _ = try await repository.save(
            sender(named: "Caller", slug: "caller", targeting: "untitled_flow_2"),
            at: UITest.t0
        )
        let model = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        // Loading already ran the repair, so a second pass finds nothing.
        #expect(try await repository.flow(id: isp.id)?.slug == "isp_power_cycle")
        #expect(try await repository.flow(id: lamp.id)?.slug == "untitled_flow_2")
        #expect(model.flow(isp.id)?.slug == "isp_power_cycle")
        #expect(await model.repairUntitledSlugs() == 0)
        await model.stop()
        await runtime.stop()
    }

    @Test("loading the Flows runs the repair")
    func reloadRepairs() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        let isp = try await repository.save(Flow(slug: "untitled_flow", name: "ISP Power Cycle"), at: UITest.t0)
        let model = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        #expect(try await repository.flow(id: isp.id)?.slug == "isp_power_cycle")
        #expect(model.flow(isp.id)?.slug == "isp_power_cycle")
        await model.stop()
        await runtime.stop()
    }
}
