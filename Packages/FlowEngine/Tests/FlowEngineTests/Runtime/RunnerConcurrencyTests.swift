// RunnerConcurrencyTests — the global cap, per-Flow serialisation and queue cancellation (PRD §5.2;
// ADR 0017, ADR 0023 §4).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Runner concurrency (ADR 0023 §4)")
struct RunnerConcurrencyTests {
    typealias Build = FlowBuilder

    struct Blocking {
        let harness: RunnerHarness
        let gate: Gate
        let probe: Probe
    }

    static func blockingHarness(maxConcurrentRuns: Int = 8) -> Blocking {
        let gate = Gate()
        let probe = Probe()
        let harness = RunnerHarness(maxConcurrentRuns: maxConcurrentRuns) {
            $0.register(BlockingExecutor(gate: gate, probe: probe), for: .notify)
        }
        return Blocking(harness: harness, gate: gate, probe: probe)
    }

    static func blockingFlow(_ slug: Slug) -> Flow {
        Build.chain(slug, [Build.action("hold", .notify), Build.transform("after", ["ok": true])])
    }

    @Test("Nine runs of nine Flows: eight execute, the ninth waits for a slot, then gets the freed one")
    func limiter() async throws {
        let blocking = Self.blockingHarness()
        let (harness, gate, probe) = (blocking.harness, blocking.gate, blocking.probe)
        let flows = (1 ... 9).compactMap { Slug(rawValue: "flow_\($0)") }.map(Self.blockingFlow)
        var ids: [RunID] = []
        for flow in flows {
            try await ids.append(harness.start(flow))
        }
        await probe.waitFor(count: 8)
        #expect(await eventually { await harness.coordinator.waitingForSlotCount == 1 })
        #expect(await harness.coordinator.runningCount == 8)
        let running = await probe.started
        #expect(Set(running).count == 8)
        let waiting = try #require(flows.first { !running.contains($0.slug.rawValue) })
        let freed = try #require(flows.firstIndex { $0.slug.rawValue == running[0] })

        await gate.open(running[0])
        _ = await harness.coordinator.completion(of: ids[freed])
        await probe.waitFor(count: 10)
        #expect(await probe.started.last == waiting.slug.rawValue)
        #expect(await harness.coordinator.runningCount == 8)
        #expect(await harness.coordinator.waitingForSlotCount == 0)
        for flow in flows where flow.slug.rawValue != running[0] {
            await gate.open(flow.slug.rawValue)
        }
        for id in ids {
            #expect(await harness.coordinator.completion(of: id)?.run.status == .succeeded)
        }
        #expect(await harness.coordinator.runningCount == 0)
    }

    @Test("Two runs of one Flow never interleave: the second starts after the first finishes")
    func perFlowSerialisation() async throws {
        let blocking = Self.blockingHarness()
        let (harness, gate, probe) = (blocking.harness, blocking.gate, blocking.probe)
        let flow = Self.blockingFlow("serial")
        let first = try await harness.start(flow)
        let second = try await harness.start(flow)
        await probe.waitFor(count: 1)
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        #expect(await probe.started.count == 1)
        #expect(await harness.coordinator.runningCount == 1)
        #expect(await harness.store.runs.map(\.id) == [first])
        await gate.open("serial")
        await gate.open("serial")
        _ = await harness.coordinator.completion(of: second)
        let executions = await harness.store.executions
        let lastOfFirst = try #require(executions.lastIndex { $0.runID == first })
        let firstOfSecond = try #require(executions.firstIndex { $0.runID == second })
        #expect(lastOfFirst < firstOfSecond)
        #expect(await harness.store.runs.map(\.id) == [first, second])
        #expect(await harness.store.runs.map(\.status) == [.succeeded, .succeeded])
    }

    @Test("Cancelling a queued run records it aborted without executions")
    func cancelQueued() async throws {
        let blocking = Self.blockingHarness()
        let (harness, gate, probe) = (blocking.harness, blocking.gate, blocking.probe)
        let flow = Self.blockingFlow("queue")
        let first = try await harness.start(flow)
        let second = try await harness.start(flow)
        await probe.waitFor(count: 1)
        await harness.coordinator.cancel(second)
        let aborted = try #require(await harness.coordinator.completion(of: second))
        #expect(aborted.run.status == .aborted)
        #expect(aborted.run.error?.code == "cancelled")
        #expect(aborted.returnValue == nil)
        #expect(await harness.executions(second).isEmpty)
        #expect(await harness.store.run(second)?.status == .aborted)
        await gate.open("queue")
        #expect(await harness.coordinator.completion(of: first)?.run.status == .succeeded)
    }

    @Test("Cancelling a run that waits for a limiter slot aborts it without executing")
    func cancelWaitingForSlot() async throws {
        let blocking = Self.blockingHarness(maxConcurrentRuns: 1)
        let (harness, gate, probe) = (blocking.harness, blocking.gate, blocking.probe)
        let holder = try await harness.start(Self.blockingFlow("holder"))
        await probe.waitFor(count: 1)
        let waiter = try await harness.start(Self.blockingFlow("waiter"))
        #expect(await eventually { await harness.coordinator.waitingForSlotCount == 1 })
        await harness.coordinator.cancel(waiter)
        let outcome = try #require(await harness.coordinator.completion(of: waiter))
        #expect(outcome.run.status == .aborted)
        #expect(await harness.executions(waiter).isEmpty)
        #expect(await harness.coordinator.waitingForSlotCount == 0)
        await gate.open("holder")
        #expect(await harness.coordinator.completion(of: holder)?.run.status == .succeeded)
        #expect(await harness.coordinator.runningCount == 0)
    }

    @Test("Unknown and finished ids: no outcome, no completion, cancel is a no-op")
    func unknownIDs() async throws {
        let harness = RunnerHarness()
        let stranger = RunID()
        #expect(await harness.coordinator.outcome(of: stranger) == nil)
        #expect(await harness.coordinator.completion(of: stranger) == nil)
        await harness.coordinator.cancel(stranger)
        let outcome = try await harness.run(RunnerFixture.load("fan-out"))
        await harness.coordinator.cancel(outcome.run.id)
        #expect(await harness.coordinator.outcome(of: outcome.run.id) == outcome)
    }

    @Test("A Flow's queue keeps draining after it went idle")
    func drainRestarts() async throws {
        let harness = RunnerHarness()
        let flow = try RunnerFixture.load("fan-out")
        let first = try await harness.run(flow)
        let second = try await harness.run(flow)
        #expect(first.run.id != second.run.id)
        #expect(second.run.status == .succeeded)
    }
}

@Suite("RunLimiter (ADR 0023 §4)")
struct RunLimiterTests {
    @Test("Hands slots over in FIFO order, with reacquire ahead of fresh waiters")
    func fifoAndPriority() async throws {
        let limiter = RunLimiter(slots: 1)
        let probe = Probe()
        try await limiter.acquire()
        let first = Task {
            try await limiter.acquire()
            await probe.record("first")
        }
        #expect(await eventually { await limiter.waiting == 1 })
        let second = Task {
            try await limiter.acquire()
            await probe.record("second")
        }
        #expect(await eventually { await limiter.waiting == 2 })
        let back = Task {
            await limiter.reacquire()
            await probe.record("reacquired")
        }
        #expect(await eventually { await limiter.waiting == 3 })
        for count in 1 ... 3 {
            await limiter.release()
            await probe.waitFor(count: count)
        }
        try await value(of: first, "the first waiter")
        try await value(of: second, "the second waiter")
        try await value(of: back, "the reacquiring task")
        #expect(await probe.events == ["reacquired", "first", "second"])
        #expect(await limiter.inUse == 1)
        await limiter.release()
        await limiter.release()
        #expect(await limiter.inUse == 0)
        await limiter.reacquire()
        #expect(await limiter.inUse == 1)
    }

    @Test("A cancelled waiter leaves the queue and throws; capacity is at least one")
    func cancellation() async throws {
        let limiter = RunLimiter(slots: 0)
        #expect(limiter.capacity == 1)
        try await limiter.acquire()
        let waiter = Task { try await limiter.acquire() }
        #expect(await eventually { await limiter.waiting == 1 })
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await value(of: waiter, "the cancelled waiter") }
        #expect(await limiter.waiting == 0)
        let already = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await limiter.acquire()
        }
        await #expect(throws: CancellationError.self) { try await value(of: already, "the pre-cancelled waiter") }
        #expect(await limiter.waiting == 0)
        #expect(await limiter.inUse == 1)
    }
}
