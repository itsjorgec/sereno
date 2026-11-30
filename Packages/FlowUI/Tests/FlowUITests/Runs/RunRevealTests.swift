// RunRevealTests — a plain click on an approval notification opens Sereno on the Flow with the waiting run selected
// (D-148): `AppModel.showRun(_:of:)` through the host's `onRunRequested`, before and after the Flows load. In-memory
// runtime, invented data only.

import FlowEngine
@testable import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Opening a run from a notification (D-148)")
@MainActor
struct RunRevealTests {
    private struct Setup {
        let runtime: AppRuntime
        let app: AppModel
        let services: NoHostServices
        let target: Flow
        let other: Flow
        let run: RunID
    }

    private func setup() async throws -> Setup {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        let target = try await repository.save(WaitingRunsTests.flow, at: UITest.t0)
        let other = try await repository.save(Flow(slug: "other", name: "Hall sensor"), at: UITest.t0)
        var builder = RunBuilder(flow: target, status: .waiting, startedAt: UITest.t0.addingTimeInterval(-60))
        builder.run.finishedAt = nil
        let root = builder.add("start")
        builder.add("ask", after: root, status: .waiting, output: .null)
        let runs = try #require(await runtime.runRepository)
        try await runs.recordRunStarted(builder.run)
        for execution in builder.executions {
            try await runs.recordExecutionFinished(execution)
        }
        try await runs.recordRunFinished(builder.run)
        let services = NoHostServices()
        let app = try AppModel(
            runtime: runtime, services: services, defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
        return Setup(runtime: runtime, app: app, services: services, target: target, other: other, run: builder.run.id)
    }

    @Test("a request from the host before the Flows load opens the Flow, the drawer and selects the run")
    func beforeLoad() async throws {
        let setup = try await setup()
        let app = setup.app
        let request = try #require(setup.services.onRunRequested)
        request(setup.target.id, setup.run)
        app.start()
        await app.waitUntilLoaded()
        #expect(app.openFlowID == setup.target.id)
        #expect(app.selectedSection == .flows)
        #expect(app.drawerScope == .openFlow)
        #expect(app.layout.drawerOpen)
        let runs = RunsModel(app: app, calendar: .fixed(), tickInterval: .seconds(3600), now: { UITest.t0 })
        runs.start()
        await runs.settle()
        #expect(runs.selectedRunID == setup.run)
        #expect(app.runSelectionRequest == nil)
        runs.stop()
        await app.stop()
        await setup.runtime.stop()
    }

    @Test("with another Flow open in another section, the open drawer switches and selects the run")
    func whileLoaded() async throws {
        let setup = try await setup()
        let app = setup.app
        app.start()
        await app.waitUntilLoaded()
        app.open(setup.other.id)
        app.drawerScope = .openFlow
        let runs = RunsModel(app: app, calendar: .fixed(), tickInterval: .seconds(3600), now: { UITest.t0 })
        runs.start()
        await runs.settle()
        app.showSettings()

        app.showRun(setup.run, of: setup.target.id)
        #expect(app.openFlowID == setup.target.id)
        #expect(app.selectedSection == .flows)
        #expect(app.layout.drawerOpen)
        // What the drawer's `onChange` handlers do.
        runs.syncScope()
        runs.takeRunSelectionRequest()
        await runs.settle()
        #expect(runs.selectedRunID == setup.run)
        runs.stop()
        await app.stop()
        await setup.runtime.stop()
    }

    @Test("a Flow that is gone opens nothing")
    func goneFlow() async throws {
        let setup = try await setup()
        let app = setup.app
        app.start()
        await app.waitUntilLoaded()
        app.open(setup.other.id)
        app.showSettings()
        app.showRun(setup.run, of: FlowID())
        #expect(app.openFlowID == setup.other.id)
        #expect(app.selectedSection == .settings)
        #expect(app.runSelectionRequest == nil)
        await app.stop()
        await setup.runtime.stop()
    }
}
