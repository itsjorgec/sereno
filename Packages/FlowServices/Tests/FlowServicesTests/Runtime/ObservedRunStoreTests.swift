import FlowEngine
import FlowServices
import Foundation
import Testing

@Suite("ObservedRunStore events")
struct ObservedRunStoreTests {
    @Test("recordExecutionStarted emits executionStarted with the run's flow slug, before forwarding")
    func executionStartedEvent() async throws {
        let (stream, continuation) = AsyncStream.makeStream(of: RuntimeEvent.self)
        let base = InMemoryRunStore()
        let store = ObservedRunStore(base: base, flowSlug: { _ in "evening" }, onEvent: { continuation.yield($0) })
        let run = Run(flowID: FlowID(), flowVersion: 1, startedAt: Date(timeIntervalSince1970: 0))
        let execution = try ActionExecution(
            runID: run.id,
            actionID: ActionID(),
            actionSlug: "trigger",
            actionType: .deviceEvent,
            status: .running,
            input: .null,
            startedAt: run.startedAt
        )
        try await store.recordRunStarted(run)
        try await store.recordExecutionStarted(execution)
        continuation.finish()

        var events: [RuntimeEvent] = []
        for await event in stream {
            events.append(event)
        }
        #expect(events.count == 2)
        guard case let .executionStarted(seen, slug) = events[1] else {
            Issue.record("expected executionStarted, got \(events)")
            return
        }
        #expect(seen == execution)
        #expect(slug == "evening")
        #expect(events[1].consoleLine == "execution started flow=evening action=trigger type=device_event attempt=1")
    }
}
