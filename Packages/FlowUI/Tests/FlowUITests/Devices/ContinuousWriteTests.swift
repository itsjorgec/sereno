// D-96: a continuous control follows the drag. Writes go latest-wins with one in flight per device and capability,
// release sends the final value, echoes never move the shown value backwards, and a failure restores the device's
// reported value. Every scenario ends with nothing running and no pending value (`expectIdle`): a stuck pending value
// makes the control lie about the device. Every wait has a deadline so a regression fails instead of hanging.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

/// A backend whose writes take `latency`, logging each write and the most writes ever in flight at once, and
/// echoing each written value as a state change (as a real accessory notification would).
actor SlowBackend: DeviceBackend {
    nonisolated let id = "homekit"
    private var devicesByID: [DeviceID: Device]
    private let latency: Duration
    private let continuation: AsyncStream<DeviceEvent>.Continuation
    private let stream: AsyncStream<DeviceEvent>
    private(set) var written: [JSONValue] = []
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0
    private var failAfter: Int?

    init(devices: [Device], latency: Duration) {
        devicesByID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        self.latency = latency
        (stream, continuation) = AsyncStream.makeStream()
    }

    /// Writes after the first `count` fail.
    func failWrites(after count: Int) {
        failAfter = count
    }

    func connect() async throws {}
    func devices() async throws -> [Device] {
        Array(devicesByID.values)
    }

    func read(_ device: DeviceID, _ cap: Capability) async throws -> JSONValue {
        devicesByID[device]?.value(of: cap) ?? .null
    }

    func write(_ device: DeviceID, _ cap: Capability, _ value: JSONValue) async throws {
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        defer { inFlight -= 1 }
        try? await Task.sleep(for: latency)
        if let failAfter, written.count >= failAfter {
            throw DeviceError.unreachable(device)
        }
        written.append(value)
        let previous = devicesByID[device]?.value(of: cap) ?? .null
        devicesByID[device]?.state[cap.stringValue] = value
        continuation.yield(.stateChanged(device: device, capability: cap, value: value, previous: previous, at: Date()))
    }

    nonisolated var events: AsyncStream<DeviceEvent> {
        stream
    }
}

@MainActor
struct ContinuousWriteTests {
    private let lamp = DeviceFixtures.lamp.id

    private func model(
        _ backend: SlowBackend, verifyDelay: Duration = .milliseconds(20), writeInterval: Duration = .milliseconds(2)
    ) async -> DevicesModel {
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub },
            defaults: UserDefaults(suiteName: "continuous-\(UUID().uuidString)") ?? UserDefaults(),
            pollInterval: .milliseconds(5),
            verifyDelay: verifyDelay,
            writeInterval: writeInterval
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    /// Polls `condition` until it holds or `timeout` passes; never hangs.
    private func eventually(
        timeout: Duration = .seconds(5), _ condition: @MainActor () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return await condition()
    }

    /// The invariant after every scenario: no write, wait or verification left, and no pending value.
    private func expectIdle(_ model: DevicesModel, sourceLocation: SourceLocation = #_sourceLocation) async {
        let idle = await eventually { model.writesAreIdle }
        #expect(idle, "writes still running or pending: \(model.pending)", sourceLocation: sourceLocation)
        #expect(model.pending.isEmpty, sourceLocation: sourceLocation)
    }

    private func shown(_ model: DevicesModel) -> Double? {
        model.displayedValue(of: .brightness, on: lamp)?.doubleValue
    }

    /// Drags 10, 20, … 100 against a slow write, letting the run loop turn between values, then
    /// releases at 100. Records the shown value after every step until everything is settled.
    private func drag(_ model: DevicesModel, step: Duration = .milliseconds(4)) async -> [Double] {
        var seen: [Double] = []
        for value in stride(from: 10.0, through: 100.0, by: 10.0) {
            model.set(.brightness, .number(value), on: lamp)
            seen.append(shown(model) ?? -1)
            try? await Task.sleep(for: step)
            seen.append(shown(model) ?? -1)
        }
        model.release(.brightness, .number(100), on: lamp)
        return seen
    }

    @Test func dragWritesLatestWinsWithOneInFlightAndEndsOnTheReleasedValue() async {
        // A write far slower than a drag step, so coalescing shows even on a loaded machine.
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(60))
        let model = await model(backend)
        var seen = await drag(model)
        let settled = await eventually {
            seen.append(shown(model) ?? -1)
            return model.pending.isEmpty && !model.state(of: .brightness, on: lamp).isBusy
        }
        #expect(settled)
        let written = await backend.written
        let maxInFlight = await backend.maxInFlight
        #expect(maxInFlight == 1)
        #expect(written.last == .number(100))
        // Intermediate values are skipped, not queued: far fewer writes than drag steps, and the last value once.
        #expect(written.count < 10)
        #expect(written.filter { $0 == .number(100) }.count == 1)
        // The shown value follows the drag and never goes backwards, echoes of 10, 20, … notwithstanding.
        #expect(seen == seen.sorted())
        #expect(seen.first == 10)
        #expect(model.value(of: .brightness, on: lamp) == .number(100))
        #expect(model.state(of: .brightness, on: lamp) == .verified(value: .number(100)))
        await expectIdle(model)
    }

    @Test func theControlNeverWaitsForTheDevice() async {
        // A device that takes far longer than the drag: each new value shows at once.
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(200))
        let model = await model(backend)
        model.set(.brightness, 10, on: lamp)
        #expect(shown(model) == 10)
        let started = await eventually { await backend.inFlight == 1 }
        #expect(started)
        model.set(.brightness, 20, on: lamp)
        #expect(shown(model) == 20)
        model.set(.brightness, 90, on: lamp)
        #expect(shown(model) == 90)
        model.release(.brightness, 90, on: lamp)
        let done = await eventually { await backend.written == [.number(10), .number(90)] }
        #expect(done)
        #expect(await backend.maxInFlight == 1)
        await expectIdle(model)
    }

    @Test func aSecondDragDuringVerificationIsAcceptedAtOnce() async {
        // The owner's report: after one drag the control waited (Verifying… disabled it). Now it moves again.
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(5))
        let model = await model(backend, verifyDelay: .seconds(2))
        model.set(.brightness, 30, on: lamp)
        model.release(.brightness, 30, on: lamp)
        let verifying = await eventually {
            if case .verifying = model.state(of: .brightness, on: lamp) {
                return true
            }
            if case .verified = model.state(of: .brightness, on: lamp) {
                return true
            }
            return false
        }
        #expect(verifying)
        model.set(.brightness, 70, on: lamp)
        #expect(shown(model) == 70)
        model.release(.brightness, 70, on: lamp)
        let sent = await eventually { await backend.written == [.number(30), .number(70)] }
        #expect(sent)
        model.stop()
        await expectIdle(model)
    }

    @Test func releaseSendsTheFinalValueOnlyWhenItWasNotAlreadySent() async {
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(1))
        let model = await model(backend)
        model.set(.brightness, 40, on: lamp)
        let first = await eventually { await backend.written == [.number(40)] }
        #expect(first)
        // Release on the value already sent: no second write.
        model.release(.brightness, 40, on: lamp)
        // A release that is a gesture of its own, on a value not sent: it goes out.
        model.release(.brightness, 45, on: lamp)
        let second = await eventually { await backend.written == [.number(40), .number(45)] }
        #expect(second)
        await expectIdle(model)
        #expect(await backend.written == [.number(40), .number(45)])
    }

    @Test func aValueSentInAnEarlierDragIsWrittenAgainAfterTheDeviceMoved() async {
        // Review 2026-11-05: `lastSent` from a finished drag swallowed a change and release in the same turn.
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(1))
        let model = await model(backend)
        model.set(.brightness, 40, on: lamp)
        model.release(.brightness, 40, on: lamp)
        await expectIdle(model)
        #expect(await backend.written == [.number(40)])
        // Elsewhere (the Home app, a Flow) the lamp goes to 80.
        model.handle(.stateChanged(device: lamp, capability: .brightness, value: 80, previous: 40, at: Date()))
        #expect(shown(model) == 80)
        // A keyboard step: change and release in the same main-actor turn.
        model.set(.brightness, 40, on: lamp)
        model.release(.brightness, 40, on: lamp)
        let sent = await eventually { await backend.written == [.number(40), .number(40)] }
        #expect(sent)
        await expectIdle(model)
        #expect(await backend.written == [.number(40), .number(40)])
        #expect(model.value(of: .brightness, on: lamp) == .number(40))
        #expect(shown(model) == 40)
    }

    @Test func stopDuringTheIntervalDropsTheWaitingValueAndShowsTheDevice() async {
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(30))
        let model = await model(backend, writeInterval: .milliseconds(500))
        model.set(.brightness, 10, on: lamp)
        let started = await eventually { await backend.inFlight == 1 }
        #expect(started)
        model.set(.brightness, 20, on: lamp)
        // 10 is written; 20 waits out the 500 ms interval.
        let first = await eventually { await backend.written == [.number(10)] }
        #expect(first)
        #expect(shown(model) == 20)
        model.stop()
        #expect(model.writesAreIdle)
        #expect(model.displayedValue(of: .brightness, on: lamp) == model.value(of: .brightness, on: lamp))
        #expect(shown(model) == 10)
        #expect(!model.state(of: .brightness, on: lamp).isBusy)
        try? await Task.sleep(for: .milliseconds(600))
        #expect(await backend.written == [.number(10)])
        await expectIdle(model)
    }

    @Test func stopWithAWriteInFlightStartsNoVerificationAfterwards() async {
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(50))
        let model = await model(backend)
        model.set(.brightness, 10, on: lamp)
        let started = await eventually { await backend.inFlight == 1 }
        #expect(started)
        model.stop()
        #expect(model.writesAreIdle)
        #expect(model.state(of: .brightness, on: lamp) == .idle)
        // The write returns after the stop; wait past it and past the 20 ms verify delay.
        let returned = await eventually { await backend.inFlight == 0 }
        #expect(returned)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(model.writesAreIdle)
        #expect(model.state(of: .brightness, on: lamp) == .idle)
        #expect(model.displayedValue(of: .brightness, on: lamp) == model.value(of: .brightness, on: lamp))
    }

    @Test func aFailedWriteRestoresTheReportedValueAndShowsTheError() async {
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(5))
        await backend.failWrites(after: 0)
        let model = await model(backend)
        model.set(.brightness, 90, on: lamp)
        #expect(shown(model) == 90)
        model.set(.brightness, 95, on: lamp)
        model.release(.brightness, 95, on: lamp)
        let failed = await eventually { model.state(of: .brightness, on: lamp) == .failed("Device is unreachable.") }
        #expect(failed)
        // Back to what the device reports, and the waiting value was dropped rather than sent.
        await expectIdle(model)
        #expect(shown(model) == 60)
        #expect(await backend.written.isEmpty)
    }

    @Test func colourTemperatureFollowsTheSameRule() async {
        let backend = SlowBackend(devices: DeviceFixtures.all, latency: .milliseconds(20))
        let model = await model(backend)
        for kelvin in stride(from: 3000.0, through: 5000.0, by: 250.0) {
            model.set(.colorTemperature, .number(kelvin), on: lamp)
            try? await Task.sleep(for: .milliseconds(2))
        }
        model.release(.colorTemperature, 5000, on: lamp)
        let done = await eventually { model.pending.isEmpty && !model.state(of: .colorTemperature, on: lamp).isBusy }
        #expect(done)
        #expect(await backend.maxInFlight == 1)
        #expect(await backend.written.last == .number(5000))
        await expectIdle(model)
    }
}

@MainActor
struct LatestWinsWriterTests {
    @Test func replacesTheWaitingValueAndKeepsOneInFlight() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        var sent: [Int] = []
        var inFlight = 0
        var maxInFlight = 0
        writer.send = { _, value in
            inFlight += 1
            maxInFlight = max(maxInFlight, inFlight)
            try? await Task.sleep(for: .milliseconds(10))
            sent.append(value)
            inFlight -= 1
            return true
        }
        for value in 1 ... 10 {
            writer.submit(value, for: "k")
        }
        writer.finish(10, for: "k")
        let deadline = ContinuousClock.now + .seconds(5)
        while writer.isActive("k"), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(2))
        }
        #expect(!writer.isActive("k"))
        #expect(sent == [10])
        #expect(maxInFlight == 1)
    }

    @Test func aFailureDropsTheWaitingValue() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        var sent: [Int] = []
        var started = false
        writer.send = { _, value in
            started = true
            try? await Task.sleep(for: .milliseconds(5))
            sent.append(value)
            return false
        }
        writer.submit(1, for: "k")
        let deadline = ContinuousClock.now + .seconds(5)
        while !started, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        writer.submit(2, for: "k")
        while writer.isActive("k"), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(2))
        }
        #expect(sent == [1])
        // After a failure the same value can be sent again on release.
        writer.finish(1, for: "k")
        #expect(writer.isActive("k"))
        writer.cancelAll()
        #expect(!writer.hasActivePumps)
    }

    @Test func releaseSkipsOnlyAValueSentInTheSameGesture() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        var sent: [Int] = []
        var drained: [Int] = []
        writer.send = { _, value in
            sent.append(value)
            return true
        }
        writer.drained = { _, value in drained.append(value) }
        func idle() async -> Bool {
            let deadline = ContinuousClock.now + .seconds(5)
            while writer.hasActivePumps, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(1))
            }
            return !writer.hasActivePumps
        }
        // Same gesture: 7 already went out, so its release sends nothing.
        writer.submit(7, for: "k")
        #expect(await idle())
        writer.finish(7, for: "k")
        #expect(await idle())
        #expect(sent == [7])
        // A new gesture whose change and release land in one turn: the earlier 7 must not swallow it.
        writer.submit(7, for: "k")
        writer.finish(7, for: "k")
        #expect(await idle())
        #expect(sent == [7, 7])
        #expect(drained == [7, 7])
    }

    @Test func aCancelledPumpNeverReportsDrained() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        var started = false
        var drained = 0
        writer.send = { _, _ in
            started = true
            try? await Task.sleep(for: .milliseconds(20))
            return true
        }
        writer.drained = { _, _ in drained += 1 }
        writer.submit(1, for: "k")
        let deadline = ContinuousClock.now + .seconds(5)
        while !started, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
        writer.cancelAll()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(drained == 0)
        #expect(!writer.hasActivePumps)
    }
}
