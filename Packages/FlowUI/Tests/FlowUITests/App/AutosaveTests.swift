// AutosaveTests — autosave debounce → FlowRepository.save → AppRuntime.apply, and ⌘S (ADR 0027 §2).

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Editor document — saving")
@MainActor
struct AutosaveTests {
    /// Starts a runtime and stores `flow` (version 1).
    func stored(_ flow: Flow) async throws -> (AppRuntime, Flow) {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        let saved = try await repository.save(flow, at: UITest.t0)
        await runtime.apply(flow: saved)
        return (runtime, saved)
    }

    @Test("an edit autosaves after the debounce: saved (version bump) and applied (triggers re-registered)")
    func autosave() async throws {
        let (runtime, flow) = try await stored(Flow(slug: "ticker", name: "Ticker"))
        let document = try UITest.document(flow, runtime: runtime, autosaveDelay: .milliseconds(20))
        var saves: [Flow] = []
        document.onSaved = { saves.append($0) }
        #expect(await runtime.status.registeredTriggers.isEmpty)
        document.addAction(.schedule, at: .zero, connectingFrom: nil)
        try document.update(.field(#require(document.flow.action("schedule")).id, "expression")) { flow in
            flow.actions[0].config = ["mode": "interval", "expression": "1m"]
        }
        #expect(document.saveState == .dirty)
        try await UITest.waitUntil("autosave") { document.saveState == .saved }
        #expect(document.saveCount == 1)
        #expect(saves.count == 1)
        let stored = try #require(try await runtime.flowRepository?.flow(id: flow.id))
        #expect(stored.version == 2)
        #expect(stored.actions.map(\.slug) == ["schedule"])
        #expect(document.flow.version == 2)
        #expect(await runtime.status.registeredTriggers == ["schedule": 1])
        await runtime.stop()
    }

    @Test("edits inside the debounce window save once")
    func debounce() async throws {
        let (runtime, flow) = try await stored(Flow(slug: "ticker", name: "Ticker"))
        let document = try UITest.document(flow, runtime: runtime, autosaveDelay: .milliseconds(80))
        for name in ["T", "Ti", "Tic"] {
            document.setFlowName(name)
        }
        try await UITest.waitUntil("autosave") { document.saveState == .saved }
        try await Task.sleep(for: .milliseconds(120))
        #expect(document.saveCount == 1)
        #expect(try await runtime.flowRepository?.flow(id: flow.id)?.name == "Tic")
        await runtime.stop()
    }

    @Test("⌘S saves at once, without autosave, and flush saves only when dirty")
    func saveNow() async throws {
        let (runtime, flow) = try await stored(UITest.chain())
        let document = try UITest.document(flow, runtime: runtime, autosaveDelay: nil)
        await document.flush()
        #expect(document.saveCount == 0)
        document.setFlowName("Night")
        try await Task.sleep(for: .milliseconds(30))
        #expect(document.saveState == .dirty)
        await document.save()
        #expect(document.saveState == .saved)
        #expect(try await runtime.flowRepository?.flow(id: flow.id)?.name == "Night")
        #expect(try await runtime.flowRepository?.versions(of: flow.id).count == 2)
        await runtime.stop()
    }

    @Test("a save against a stopped runtime fails visibly")
    func saveFails() async throws {
        let runtime = UITest.runtime()
        let document = try UITest.document(runtime: runtime, autosaveDelay: nil)
        document.setFlowName("Night")
        await document.save()
        #expect(document.saveState == .failed(String(describing: AppRuntimeError.notRunning)))
    }
}
