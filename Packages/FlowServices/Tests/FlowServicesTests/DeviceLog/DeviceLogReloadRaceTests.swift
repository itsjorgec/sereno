// DeviceLogReloadRaceTests — overlapping reloadSettings() calls: the newest call's settings win, whichever read
// finishes last. Reads are held at gates, so no test depends on timing.

import DeviceKit
import FlowServices
import FlowStore
import Foundation
import Testing

/// A settings source whose reads wait until the test releases them, each with the settings it is given.
private actor GatedSettings: DeviceLogSettingsSource {
    private var waiting: [CheckedContinuation<(enabled: Bool, excluded: [String]), Error>] = []

    func read() async throws -> (enabled: Bool, excluded: [String]) {
        try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    var pending: Int {
        waiting.count
    }

    /// Releases the `index`-th read (in call order) with `value`.
    func release(_ index: Int, with value: (enabled: Bool, excluded: [String])) {
        waiting[index].resume(returning: value)
    }

    func fail(_ index: Int) {
        struct Failure: Error {}
        waiting[index].resume(throwing: Failure())
    }
}

@Suite("Device log settings reload races")
struct DeviceLogReloadRaceTests {
    private func make() async throws -> (DeviceEventRecorder, GatedSettings) {
        let gate = GatedSettings()
        let database = try AppDatabase.inMemory()
        let recorder = DeviceEventRecorder(
            hub: DeviceHub(), sink: DeviceLogRepository(database: database), database: database, settings: gate
        )
        return (recorder, gate)
    }

    private func waitUntilPending(_ count: Int, _ gate: GatedSettings) async throws {
        let deadline = ContinuousClock.now + testWaitLimit
        while await gate.pending < count {
            try #require(ContinuousClock.now < deadline, "reload \(count) never reached its read")
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test("the older read finishing last does not overwrite the newer settings")
    func newestWins() async throws {
        let (recorder, gate) = try await make()
        let older = Task { await recorder.reloadSettings() }
        try await waitUntilPending(1, gate)
        let newer = Task { await recorder.reloadSettings() }
        try await waitUntilPending(2, gate)
        await gate.release(1, with: (enabled: true, excluded: ["brightness"]))
        await newer.value
        await gate.release(0, with: (enabled: false, excluded: []))
        await older.value
        let recording = await recorder.recording()
        #expect(recording.enabled == true)
        #expect(recording.excluded == ["brightness"])
    }

    @Test("reads finishing in call order leave the newest settings too")
    func inOrder() async throws {
        let (recorder, gate) = try await make()
        let older = Task { await recorder.reloadSettings() }
        try await waitUntilPending(1, gate)
        let newer = Task { await recorder.reloadSettings() }
        try await waitUntilPending(2, gate)
        await gate.release(0, with: (enabled: false, excluded: []))
        await older.value
        await gate.release(1, with: (enabled: true, excluded: ["brightness"]))
        await newer.value
        let recording = await recorder.recording()
        #expect(recording.enabled == true && recording.excluded == ["brightness"])
    }

    @Test("if the newest read fails, the older successful one still applies")
    func newestFails() async throws {
        let (recorder, gate) = try await make()
        let older = Task { await recorder.reloadSettings() }
        try await waitUntilPending(1, gate)
        let newer = Task { await recorder.reloadSettings() }
        try await waitUntilPending(2, gate)
        await gate.fail(1)
        await newer.value
        await gate.release(0, with: (enabled: true, excluded: ["temperature"]))
        await older.value
        #expect(await recorder.recording().excluded == ["temperature"])
    }
}
