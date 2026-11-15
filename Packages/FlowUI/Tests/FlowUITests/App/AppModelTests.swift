// AppModelTests — loading, status dots, Flow CRUD and the enabled toggle against an in-memory runtime
// (ADR 0027 §2, §6; DESIGN §10).

import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("App model")
@MainActor
struct AppModelTests {
    func model(_ runtime: AppRuntime) throws -> AppModel {
        try AppModel(
            runtime: runtime,
            defaults: UITest.defaults(),
            clipboard: MemoryClipboard(),
            autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
    }

    @Test("the model waits until the runtime is running before it loads")
    func waitsForRuntime() async throws {
        let runtime = UITest.runtime()
        let model = try model(runtime)
        model.start()
        try await UITest.waitUntil("waiting") { model.loadState == .waitingForRuntime }
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.loadState == .waitingForRuntime)
        await runtime.start()
        await model.waitUntilLoaded()
        #expect(model.loadState == .loaded)
        #expect(model.flows.isEmpty)
        #expect(model.document == nil)
        await model.stop()
        await runtime.stop()
    }

    @Test("loading lists the Flows by name, marks them never run and reopens the remembered Flow")
    func loadsAndRestores() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        try await repository.save(Flow(slug: "b", name: "Bravo"), at: UITest.t0)
        try await repository.save(Flow(slug: "a", name: "Alpha"), at: UITest.t0)
        let defaults = try UITest.defaults()
        let first = AppModel(runtime: runtime, defaults: defaults, autosaveDelay: nil, pollInterval: .milliseconds(5))
        first.start()
        await first.waitUntilLoaded()
        #expect(first.flows.map(\.name) == ["Alpha", "Bravo"])
        #expect(first.document?.flow.name == "Alpha")
        #expect(first.runSummaries.values.allSatisfy { $0 == .never })
        first.open(first.flows[1].id)
        await first.stop()
        let second = AppModel(runtime: runtime, defaults: defaults, autosaveDelay: nil, pollInterval: .milliseconds(5))
        second.start()
        await second.waitUntilLoaded()
        #expect(second.document?.flow.name == "Bravo")
        await second.stop()
        await runtime.stop()
    }

    @Test("status dots come from the last stored run and then from runtime events")
    func statusDots() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        let flow = try await repository.save(Flow(slug: "a", name: "Alpha"), at: UITest.t0)
        let runs = try #require(await runtime.runRepository)
        let finished = UITest.t0.addingTimeInterval(5)
        var run = Run(flowID: flow.id, flowVersion: 1, startedAt: UITest.t0)
        try await runs.recordRunStarted(run)
        run.status = .failed
        run.finishedAt = finished
        try await runs.recordRunFinished(run)
        let model = try model(runtime)
        model.start()
        await model.waitUntilLoaded()
        #expect(model.runSummaries[flow.id] == FlowRunSummary(dot: .failed, at: finished))
        let next = Run(flowID: flow.id, flowVersion: 1, startedAt: finished)
        model.handle(.runStarted(next, flowSlug: "a"))
        #expect(model.runSummaries[flow.id]?.dot == .running)
        var done = next
        done.status = .succeeded
        done.finishedAt = finished.addingTimeInterval(1)
        model.handle(.runFinished(done, flowSlug: "a"))
        #expect(model.runSummaries[flow.id] == FlowRunSummary(dot: .succeeded, at: done.finishedAt))
        await model.stop()
        await runtime.stop()
    }

    @Test("new, duplicate (disabled, _copy slug, fresh action ids), rename and delete")
    func crud() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let model = try model(runtime)
        model.start()
        await model.waitUntilLoaded()
        let created = try #require(await model.createFlow())
        #expect(created.slug == "untitled_flow")
        #expect(model.openFlowID == created.id)
        #expect(model.renamingFlowID == created.id)
        let second = try #require(await model.createFlow())
        #expect(second.slug == "untitled_flow_2")

        model.document?.addAction(.schedule, at: .zero, connectingFrom: nil)
        await model.document?.save()
        let copy = try #require(await model.duplicateFlow(second.id))
        #expect(copy.slug == "untitled_flow_2_copy")
        #expect(copy.name == "Untitled Flow copy")
        #expect(!copy.enabled)
        #expect(copy.actions.map(\.slug) == ["schedule"])
        #expect(copy.actions.first?.id != model.flow(second.id)?.actions.first?.id)

        await model.renameFlow(created.id, to: "  Morning  ")
        #expect(try await runtime.flowRepository?.flow(id: created.id)?.name == "Morning")
        #expect(model.flow(created.id)?.slug == "morning")
        #expect(try await runtime.flowRepository?.flow(id: created.id)?.slug == "morning")

        await model.deleteFlow(copy.id)
        #expect(model.flows.count == 2)
        #expect(try await runtime.flowRepository?.flow(id: copy.id) == nil)
        #expect(model.openFlowID != nil && model.openFlowID != copy.id)
        await model.stop()
        await runtime.stop()
    }

    @Test("renaming the open Flow goes through its document; the enabled switch goes through the runtime")
    func openFlowRenameAndEnable() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let model = try model(runtime)
        model.start()
        await model.waitUntilLoaded()
        let flow = try #require(await model.createFlow())
        await model.renameFlow(flow.id, to: "Night")
        #expect(model.document?.flow.name == "Night")
        #expect(model.visibleFlows.first?.name == "Night")
        #expect(model.document?.canUndo == true)
        await model.setEnabled(false, for: flow.id)
        #expect(model.document?.flow.enabled == false)
        let stored = try #require(try await runtime.flowRepository?.flow(id: flow.id))
        #expect(stored.name == "Night")
        #expect(!stored.enabled)
        #expect(await runtime.status.enabledFlowCount == 0)
        await model.stop()
        await runtime.stop()
    }

    @Test("export writes .flow.json named after the slug")
    func export() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let model = try model(runtime)
        model.start()
        await model.waitUntilLoaded()
        let flow = try #require(await model.createFlow())
        let (data, filename) = try await model.exportDocument(for: flow.id)
        #expect(filename == "untitled_flow.flow.json")
        #expect(String(bytes: data, encoding: .utf8)?.contains("\"sereno.flow\"") == true)
        await model.stop()
        await runtime.stop()
    }

    @Test("export masks a typed token and keeps credential references and the webhook secret name")
    func exportRedacts() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        try await runtime.secretStore?.setSecret("x-value", named: "webhook.leaky.hook")
        let model = try model(runtime)
        model.start()
        await model.waitUntilLoaded()
        let token = "Bearer abcdefghijklmnopqrstuvwxyz0123456789"
        let flow = Flow(
            slug: "leaky", name: "Leaky",
            actions: [
                Action(slug: "hook", type: .webhook, name: "Hook", config: ["secret": "webhook.leaky.hook"]),
                Action(
                    slug: "call", type: .httpRequest, name: "Call",
                    config: ["headers": ["Authorization": .string(token), "X-Key": "{{ credentials.api_key }}"]],
                    position: Point(x: 0, y: 140)
                ),
            ],
            edges: [Edge(from: "hook", to: "call")]
        )
        let saved = try #require(await runtime.flowRepository?.save(flow, at: UITest.t0))
        await model.reload()
        let (data, _) = try await model.exportDocument(for: saved.id)
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(!text.contains("abcdefghijklmnopqrstuvwxyz0123456789"))
        #expect(text.contains("{{ credentials.api_key }}"))
        #expect(text.contains("webhook.leaky.hook"))
        #expect(text.contains(SecretRedactor.mask))
        await model.stop()
        await runtime.stop()
    }

    @Test("pane layout, sort and theme persist under ui.*, and the drawer opens in all-Flows mode from Runs")
    func persistence() throws {
        let defaults = try UITest.defaults()
        let runtime = UITest.runtime()
        let model = AppModel(runtime: runtime, defaults: defaults)
        model.layout.sidebarWidth = 300
        model.toggleInspector()
        model.sort = .lastRun
        model.theme = .dark
        model.openRunsDrawer()
        #expect(model.drawerScope == .allFlows)
        model.toggleDrawer()
        model.toggleDrawer()
        #expect(model.drawerScope == .openFlow)
        let reloaded = AppModel(runtime: runtime, defaults: defaults)
        #expect(reloaded.layout.sidebarWidth == 300)
        #expect(reloaded.layout.inspectorCollapsed)
        #expect(reloaded.layout.drawerOpen)
        #expect(reloaded.sort == .lastRun)
        #expect(reloaded.theme == .dark)
    }
}
