// BuiltInLiveRefreshTests — the Built-in table follows device-log flushes instead of a 5 s poll: one reload per
// burst, a slow safety poll, and the plain poll when there is no runtime (previews, injected repository).

import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Built-in live refresh")
@MainActor
struct BuiltInLiveRefreshTests {
    private static let anchor = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeModel() async throws -> (DataModel, AppDatabase) {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        try await DataPreview.seedDeviceLog(database, now: Self.anchor)
        let defaults = try #require(UserDefaults(suiteName: "live-\(UUID().uuidString)"))
        let model = DataModel(
            runtime: nil, tables: database.userTables, deviceLog: DeviceLogRepository(database: database),
            defaults: defaults, now: { Self.anchor }
        )
        await model.start()
        return (model, database)
    }

    private func appendRow(_ database: AppDatabase) async throws {
        try await DeviceLogRepository(database: database).append([DeviceLogEntry(
            deviceID: "lamp-1", capability: "on", value: true, previous: false, kind: .state, observedAt: Self.anchor
        )])
    }

    @Test("the intervals: 250 ms coalescing, a 30 s safety poll, 5 s polling without a runtime")
    func intervals() {
        #expect(DataModel.flushCoalesceWindow == .milliseconds(250))
        #expect(DataModel.safetyPollInterval == .seconds(30))
        #expect(DataModel.fallbackPollInterval == .seconds(5))
    }

    @Test("a flush reloads the stats and the open built-in page; a burst of flushes is one reload")
    func flushReloadsAndCoalesces() async throws {
        let (model, database) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        #expect(model.page?.totalCount == 40)
        let (stream, continuation) = AsyncStream<DeviceLogFlush>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // A wide window so a loaded machine cannot stretch the burst past it: the burst below takes ~50 ms, the
        // window is 10x that, and the test checks the burst really finished inside it before it counts reloads.
        let window = Duration.milliseconds(500)
        let task = Task { await model.keepStatsFresh(flushes: stream, safetyPoll: .seconds(3600), coalesce: window) }
        try await UITest.waitUntil("the initial load") { model.builtInReloads >= 1 }
        #expect(model.builtInReloads == 1)

        try await appendRow(database)
        let clock = ContinuousClock()
        let started = clock.now
        for _ in 0 ..< 5 {
            continuation.yield(DeviceLogFlush(rows: 1, at: Self.anchor))
            try await Task.sleep(for: .milliseconds(10))
        }
        let burst = clock.now - started
        try await UITest.waitUntil("the flush reload") { model.builtInReloads >= 2 }
        #expect(model.builtInSummaries.first?.info.rowCount == 41)
        #expect(model.page?.totalCount == 41)
        // "Nothing else happens" can only be waited out: two windows after the reload, no pending reload and no
        // third reload. Only meaningful when the whole burst fell inside one window; if a stalled machine
        // stretched it past that, the flushes legitimately made two reloads and the count says nothing.
        try await Task.sleep(for: window * 2)
        if burst < window {
            #expect(model.builtInReloads == 2, "five flushes within the window are one reload")
        }
        #expect(model.pendingBuiltInReload == nil)
        let before = model.builtInReloads

        try await appendRow(database)
        continuation.yield(DeviceLogFlush(rows: 1, at: Self.anchor))
        try await UITest.waitUntil("the next flush reloads again") { model.builtInReloads > before }
        #expect(model.page?.totalCount == 42)

        task.cancel()
        await task.value
        #expect(model.pendingBuiltInReload == nil)
    }

    @Test("query mode keeps its result: a flush reloads the stats, not the page")
    func queryModeKeepsPage() async throws {
        let (model, database) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        model.setQueryMode(true)
        let (stream, continuation) = AsyncStream<DeviceLogFlush>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task { await model.keepStatsFresh(flushes: stream, safetyPoll: .seconds(3600)) }
        try await UITest.waitUntil("the initial load") { model.builtInReloads == 1 }
        try await appendRow(database)
        continuation.yield(DeviceLogFlush(rows: 1, at: Self.anchor))
        try await UITest.waitUntil("the flush reload") { model.builtInReloads == 2 }
        #expect(model.builtInSummaries.first?.info.rowCount == 41)
        #expect(model.page?.totalCount == 40)
        task.cancel()
        await task.value
    }

    @Test("the safety poll reloads without any flush")
    func safetyPoll() async throws {
        let (model, _) = try await makeModel()
        let (stream, _) = AsyncStream<DeviceLogFlush>.makeStream()
        let task = Task { await model.keepStatsFresh(flushes: stream, safetyPoll: .milliseconds(20)) }
        try await UITest.waitUntil("two safety reloads") { model.builtInReloads >= 3 }
        task.cancel()
        await task.value
    }

    @Test("without a flush stream the model polls")
    func fallbackPoll() async throws {
        let (model, database) = try await makeModel()
        let task = Task { await model.keepStatsFresh(flushes: nil, poll: .milliseconds(20)) }
        try await UITest.waitUntil("the initial load") { model.builtInReloads >= 1 }
        try await appendRow(database)
        try await UITest.waitUntil("a polled reload sees the row") {
            model.builtInSummaries.first?.info.rowCount == 41
        }
        task.cancel()
        await task.value
    }
}
