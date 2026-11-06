// DeviceLogFlushTests — the recorder announces each write that changed `device_state_log` (a flush that appended
// rows, a prune that deleted some) so the Data tab reloads on writes instead of polling; a reader that never
// drains cannot block it, and the runtime passes the stream through across a start.

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("Device log flushes")
struct DeviceLogFlushTests {
    typealias Fix = DeviceLogFixture

    @Test("a batch write publishes one flush with its row count; the start-time cache refresh publishes nothing")
    func flushAfterBatchWrite() async throws {
        let harness = try await RecorderHarness.make(batchSize: 2)
        var flushes = harness.recorder.flushes().makeAsyncIterator()
        await harness.recorder.start()
        await harness.setTemperature(21.5, from: 20)
        await harness.backend.setReachable(Fix.lampID, false)
        try await harness.waitForStats("two rows written") { $0.written == 2 }

        let flush = try #require(await flushes.next())
        #expect(flush == DeviceLogFlush(rows: 2, at: Fix.t0), "the first value is the batch, not the cache refresh")
        await harness.recorder.stop()
    }

    @Test("the tick flush publishes too, and a failed append publishes nothing")
    func tickFlushAndFailure() async throws {
        let harness = try await RecorderHarness.make(failures: 1)
        var flushes = harness.recorder.flushes().makeAsyncIterator()
        await harness.recorder.start()
        await harness.setTemperature(21, from: 20)
        try await harness.waitForStats("one buffered row") { $0.buffered == 1 }
        await harness.clock.advance(by: 1)
        try await harness.waitForStats("the failed batch dropped") { $0.dropped == 1 }

        await harness.setTemperature(22, from: 21)
        try await harness.waitForStats("one buffered row") { $0.buffered == 1 }
        await harness.clock.advance(by: 1)
        let flush = try #require(await flushes.next())
        #expect(flush == DeviceLogFlush(rows: 1, at: Fix.t0.addingTimeInterval(2)))
        await harness.recorder.stop()
    }

    @Test("a reader that never drains cannot block the recorder, and it keeps only the newest flush")
    func slowReaderNeverBlocks() async throws {
        let harness = try await RecorderHarness.make(batchSize: 1)
        let stream = harness.recorder.flushes()
        await harness.recorder.start()
        for step in 1 ... 50 {
            await harness.setTemperature(Double(20 + step), from: Double(19 + step))
        }
        try await harness.waitForStats("fifty rows written") { $0.written == 50 }
        await harness.recorder.didPrune(rows: 7)

        var flushes = stream.makeAsyncIterator()
        #expect(await flushes.next() == DeviceLogFlush(rows: 7, at: Fix.t0), "only the newest value is kept")
        await harness.recorder.stop()
        #expect(try await harness.entries().count == 50)
    }

    @Test("didPrune publishes only when rows were deleted; every subscriber gets each flush")
    func pruneAndFanOut() async throws {
        let harness = try await RecorderHarness.make()
        var first = harness.recorder.flushes().makeAsyncIterator()
        var second = harness.recorder.flushes().makeAsyncIterator()
        #expect(harness.recorder.flushBus.subscriberCount == 2)
        await harness.recorder.didPrune(rows: 0)
        await harness.recorder.didPrune(rows: 3)
        #expect(await first.next() == DeviceLogFlush(rows: 3, at: Fix.t0))
        #expect(await second.next() == DeviceLogFlush(rows: 3, at: Fix.t0))
    }

    @Test("the runtime passes flushes and prunes through deviceLogFlushes(), subscribed before start")
    func runtimePassThrough() async throws {
        let harness = try RuntimeHarness()
        var flushes = harness.runtime.deviceLogFlushes().makeAsyncIterator()
        try await harness.startAndRefresh()
        let deviceLog = try #require(await harness.runtime.deviceLog)
        let hubCount = try #require(await harness.runtime.deviceHub?.devices().count)
        try await harness.waitUntil("the cache holds every hub device") {
            try await deviceLog.devices().count == hubCount
        }
        await harness.setTemperature(23, from: 21)
        try await harness.waitUntil("one buffered row") {
            await harness.runtime.recorderStats()?.buffered == 1
        }
        await harness.clock.advance(by: 1)
        #expect(await flushes.next()?.rows == 1)

        try await deviceLog.append([
            DeviceLogEntry(deviceID: "d", capability: "c", value: 1, observedAt: RuntimeHarness.t0),
        ])
        await harness.clock.advance(by: 31 * 86400)
        #expect(try await harness.runtime.pruneAll().deviceLog.rowsDeleted == 2)
        #expect(await flushes.next()?.rows == 2)
        await harness.runtime.stop()
    }
}
