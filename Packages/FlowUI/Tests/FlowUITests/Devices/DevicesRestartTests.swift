// DevicesRestartTests — the window keeps one `DevicesModel` (`AppModel.devicesModel`) and starts it on every visit to
// Devices and stops it on every leave. Start → stop → start must leave the section working as on the first visit:
// one subscription to the device event log's flushes (a flush re-reads the open page once, never with no page open,
// never after `stop()`), and manual writes sent and reported again (Writing… → verified). Fakes only: a gated
// backend, a fake log and a flush bus of our own.

import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@Suite("Devices section across leave and return")
@MainActor
struct DevicesRestartTests {
    private static let now = Date(timeIntervalSince1970: 10000)
    private let lamp = DeviceFixtures.lamp

    // MARK: Flushes of the device event log

    private func logModel(_ log: FakeDeviceLog, bus: DeviceLogFlushBus) async -> DevicesModel {
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "homekit", devices: DeviceFixtures.all))
        await hub.connectAll()
        var access = log.access
        access.flushes = { bus.flushes() }
        let model = DevicesModel(
            hubProvider: { hub },
            defaults: UserDefaults(suiteName: "devices-restart-\(UUID().uuidString)") ?? UserDefaults(),
            clock: { Self.now },
            pollInterval: .milliseconds(5),
            deviceLog: access
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    private func standardLog() async -> FakeDeviceLog {
        let log = FakeDeviceLog(recording: DeviceLogRecording(enabled: true, excluded: []))
        await log.set(changes: ["brightness": Self.now.addingTimeInterval(-3600)], for: lamp.id)
        return log
    }

    /// Publishes one flush and waits until the model has handled it, then for the read it started, if any.
    private func flush(_ bus: DeviceLogFlushBus, into model: DevicesModel) async {
        let seen = model.logFlushesSeen
        bus.publish(DeviceLogFlush(rows: 1, at: Self.now))
        await until("the flush reached the model") { model.logFlushesSeen == seen + 1 }
        await model.pageLogLoaded()
    }

    @Test func aFlushWhileAPageIsOpenReReadsItOnceAndShowsTheNewerTime() async {
        let log = await standardLog()
        let bus = DeviceLogFlushBus()
        let model = await logModel(log, bus: bus)
        model.open(lamp.id)
        await model.pageLogLoaded()
        #expect(model.changedText(of: .brightness, on: lamp.id) == "Changed 1 h ago")
        let reads = await log.reads.count
        // The catch-up row of a change made while Sereno was not running, written after launch.
        await log.set(changes: ["brightness": Self.now.addingTimeInterval(-60)], for: lamp.id)
        await flush(bus, into: model)
        #expect(await log.reads.count == reads + 1)
        #expect(model.changedText(of: .brightness, on: lamp.id) == "Changed 1 min ago")
        #expect(bus.subscriberCount == 1)
        model.stop()
    }

    @Test func aFlushWithNoPageOpenReadsNothing() async {
        let log = await standardLog()
        let bus = DeviceLogFlushBus()
        let model = await logModel(log, bus: bus)
        let reads = await log.reads.count
        await flush(bus, into: model)
        #expect(await log.reads.count == reads)
        #expect(model.pageChanges == nil)
        model.stop()
    }

    @Test func afterStopNoFlushIsFollowed() async {
        let log = await standardLog()
        let bus = DeviceLogFlushBus()
        let model = await logModel(log, bus: bus)
        model.open(lamp.id)
        await model.pageLogLoaded()
        model.stop()
        await until("the flush subscription ended") { bus.subscriberCount == 0 }
        let reads = await log.reads.count
        let seen = model.logFlushesSeen
        bus.publish(DeviceLogFlush(rows: 1, at: Self.now))
        await Task.yield()
        #expect(model.logFlushesSeen == seen)
        #expect(await log.reads.count == reads)
    }

    @Test func stopThenStartFollowsFlushesOnceEach() async {
        let log = await standardLog()
        let bus = DeviceLogFlushBus()
        let model = await logModel(log, bus: bus)
        model.open(lamp.id)
        await model.pageLogLoaded()
        for _ in 0 ..< 3 {
            model.stop()
            model.start()
            await model.waitUntilLoaded()
        }
        await until("exactly one flush subscription") { bus.subscriberCount == 1 }
        await model.pageLogLoaded()
        let reads = await log.reads.count
        await flush(bus, into: model)
        await flush(bus, into: model)
        #expect(await log.reads.count == reads + 2, "one read per flush, not two")
        #expect(bus.subscriberCount == 1)
        model.stop()
    }

    // MARK: Writes after a return

    private func writeModel(_ backend: GatedBackend) async -> DevicesModel {
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub },
            defaults: UserDefaults(suiteName: "devices-restart-\(UUID().uuidString)") ?? UserDefaults(),
            pollInterval: .milliseconds(5),
            verifyDelay: .zero,
            writeInterval: .zero
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    /// Releases `value` on the lamp's switch and expects Writing… while the backend holds it, then verified.
    private func expectReportedToggle(
        _ value: Bool, _ model: DevicesModel, _ backend: GatedBackend,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let before = await backend.started.count
        model.release(.onOff, .bool(value), on: lamp.id)
        await until("the write was sent", sourceLocation: sourceLocation) {
            let started = await backend.started.count
            let held = await backend.held
            return started == before + 1 && held == 1
        }
        #expect(model.state(of: .onOff, on: lamp.id) == .writing, sourceLocation: sourceLocation)
        await backend.open()
        await until("the write was verified", sourceLocation: sourceLocation) {
            model.state(of: .onOff, on: lamp.id) == .verified(value: .bool(value)) && model.writesAreIdle
        }
        #expect(model.value(of: .onOff, on: lamp.id) == .bool(value), sourceLocation: sourceLocation)
    }

    @Test func aSwitchWrittenAfterLeavingAndReturningIsSentAndReported() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await writeModel(backend)
        await expectReportedToggle(false, model, backend)
        model.stop()
        model.start()
        await model.waitUntilLoaded()
        #expect(model.loadState == .loaded)
        await expectReportedToggle(true, model, backend)
        #expect(await backend.written == [false, true])
        model.stop()
        await backend.openAll()
    }

    @Test func aWriteStillInFlightWhenLeavingDoesNotSilenceTheNextVisit() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await writeModel(backend)
        model.release(.onOff, false, on: lamp.id)
        await until("the first write is held") { await backend.held == 1 }
        // Leave while it is in flight: it goes out unreported.
        model.stop()
        #expect(model.state(of: .onOff, on: lamp.id) == .idle)
        model.start()
        await model.waitUntilLoaded()
        await backend.open()
        await until("the unreported write finished") { model.writesAreIdle }
        #expect(model.state(of: .onOff, on: lamp.id) == .idle, "the left write reports nothing")
        await expectReportedToggle(true, model, backend)
        #expect(await backend.written == [false, true])
        model.stop()
        await backend.openAll()
    }

    @Test func aReleaseOnReturnWhileTheLeftWriteIsStillInFlightIsReported() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await writeModel(backend)
        model.release(.onOff, false, on: lamp.id)
        await until("the first write is held") { await backend.held == 1 }
        model.stop()
        model.start()
        await model.waitUntilLoaded()
        // A new value while the left one is still in flight: it waits behind it, then reports.
        model.release(.onOff, true, on: lamp.id)
        await backend.open()
        await until("the second write is held") {
            let started = await backend.started
            let held = await backend.held
            return started == [false, true] && held == 1
        }
        #expect(model.state(of: .onOff, on: lamp.id) == .writing)
        await backend.open()
        await until("the second write was verified") {
            model.state(of: .onOff, on: lamp.id) == .verified(value: true) && model.writesAreIdle
        }
        model.stop()
        await backend.openAll()
    }
}
