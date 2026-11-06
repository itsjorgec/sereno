// D-96: a continuous control follows the drag. Writes go latest-wins with one in flight per device and capability,
// release sends the final value, echoes never move the shown value backwards, and a failure restores the device's
// reported value. Every scenario ends with nothing running and no pending value (`expectIdle`): a stuck pending value
// makes the control lie about the device.
//
// No assertion depends on wall-clock timing: the backend holds every write until the test opens its gate, echoes are
// injected by the test at a chosen point, the write interval and verify delay are zero (or an hour, where a test
// needs something to stay waiting), and the writer's interval sleep is gated through its `sleep` seam. `until` polls
// for an event with a 5 s bound only as a safety net; it never decides the interleaving.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

/// Waits until `condition` holds; after 5 s records an issue naming what never happened and returns `false`.
@MainActor
@discardableResult
func until(
    _ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        if await condition() {
            return true
        }
        try? await Task.sleep(for: .milliseconds(1))
    }
    if await condition() {
        return true
    }
    Issue.record("timed out waiting for: \(what)", sourceLocation: sourceLocation)
    return false
}

/// A backend that holds every write until the test opens its gate, oldest first. It never emits events: the test
/// injects echoes through `DevicesModel.handle` exactly where it wants them.
actor GatedBackend: DeviceBackend {
    nonisolated let id = "homekit"
    private var devicesByID: [DeviceID: Device]
    private var gates: [CheckedContinuation<Bool, Never>] = []
    /// Values in the order their writes started.
    private(set) var started: [JSONValue] = []
    /// Values whose writes succeeded.
    private(set) var written: [JSONValue] = []
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0

    init(devices: [Device]) {
        devicesByID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
    }

    /// Writes waiting at the gate.
    var held: Int {
        gates.count
    }

    /// Lets the oldest held write finish, succeeding or failing; `false` when none is held.
    @discardableResult
    func open(succeed: Bool = true) -> Bool {
        guard !gates.isEmpty else { return false }
        gates.removeFirst().resume(returning: succeed)
        return true
    }

    /// Cleanup: no write stays suspended after a test, even a failed one.
    func openAll() {
        while open() {}
    }

    func connect() async throws {}
    func devices() async throws -> [Device] {
        Array(devicesByID.values)
    }

    func read(_ device: DeviceID, _ cap: Capability) async throws -> JSONValue {
        devicesByID[device]?.value(of: cap) ?? .null
    }

    func write(_ device: DeviceID, _ cap: Capability, _ value: JSONValue) async throws {
        started.append(value)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        let succeed = await withCheckedContinuation { gates.append($0) }
        inFlight -= 1
        guard succeed else { throw DeviceError.unreachable(device) }
        devicesByID[device]?.state[cap.stringValue] = value
        written.append(value)
    }

    nonisolated var events: AsyncStream<DeviceEvent> {
        AsyncStream { _ in }
    }
}

@MainActor
struct ContinuousWriteTests {
    private let lamp = DeviceFixtures.lamp.id
    private static let hour = Duration.seconds(3600)

    private func model(
        _ backend: GatedBackend, verifyDelay: Duration = .zero, writeInterval: Duration = .zero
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

    /// The invariant after every scenario: no write, wait or verification left, no held write, no pending value.
    private func expectIdle(
        _ model: DevicesModel, _ backend: GatedBackend, sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await until("writes idle (pending: \(model.pending))", sourceLocation: sourceLocation) {
            model.writesAreIdle
        }
        #expect(model.pending.isEmpty, sourceLocation: sourceLocation)
        #expect(await backend.held == 0, sourceLocation: sourceLocation)
    }

    /// Waits until exactly `values` have started and the last of them is held at the gate.
    private func held(
        _ backend: GatedBackend, _ values: [JSONValue], sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await until("writes \(values) started, last held", sourceLocation: sourceLocation) {
            let started = await backend.started
            let held = await backend.held
            return started == values && held == 1
        }
    }

    private func shown(_ model: DevicesModel, _ capability: Capability = .brightness) -> Double? {
        model.displayedValue(of: capability, on: lamp)?.doubleValue
    }

    /// The device reports `value`, as a notification for one of our own earlier writes would.
    private func echo(_ model: DevicesModel, _ value: Double) {
        model.handle(.stateChanged(
            device: lamp,
            capability: .brightness,
            value: .number(value),
            previous: 0,
            at: Date()
        ))
    }

    @Test func dragWritesLatestWinsWithOneInFlightAndEndsOnTheReleasedValue() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        var seen: [Double] = []
        func drag(_ value: Double) {
            model.set(.brightness, .number(value), on: lamp)
            seen.append(shown(model) ?? -1)
        }
        drag(10)
        await held(backend, [10])
        // While 10 is in flight: 20…50 arrive, and the echo of 10 must not pull the thumb back.
        for value in [20.0, 30, 40, 50] {
            drag(value)
        }
        echo(model, 10)
        seen.append(shown(model) ?? -1)
        await backend.open()
        // 20, 30 and 40 were replaced, never queued: the next write is 50.
        await held(backend, [10, 50])
        for value in [60.0, 70, 80, 90, 100] {
            drag(value)
        }
        echo(model, 50)
        seen.append(shown(model) ?? -1)
        // Release while 50 is in flight: 100 goes out next, once.
        model.release(.brightness, 100, on: lamp)
        seen.append(shown(model) ?? -1)
        await backend.open()
        await held(backend, [10, 50, 100])
        // The device's echo of 100 arrives before the write returns: it verifies the write.
        echo(model, 100)
        seen.append(shown(model) ?? -1)
        await backend.open()
        await expectIdle(model, backend)
        seen.append(shown(model) ?? -1)
        #expect(await backend.started == [10, 50, 100])
        #expect(await backend.written == [10, 50, 100])
        #expect(await backend.maxInFlight == 1)
        #expect(seen == seen.sorted(), "shown value went backwards: \(seen)")
        #expect(seen.first == 10 && seen.last == 100)
        #expect(model.value(of: .brightness, on: lamp) == .number(100))
        #expect(model.state(of: .brightness, on: lamp) == .verified(value: .number(100)))
        await backend.openAll()
    }

    @Test func theControlNeverWaitsForTheDevice() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.set(.brightness, 10, on: lamp)
        #expect(shown(model) == 10)
        await held(backend, [10])
        // The device has not answered: every new value still shows at once.
        model.set(.brightness, 20, on: lamp)
        #expect(shown(model) == 20)
        model.set(.brightness, 90, on: lamp)
        #expect(shown(model) == 90)
        model.release(.brightness, 90, on: lamp)
        #expect(shown(model) == 90)
        await backend.open()
        await held(backend, [10, 90])
        await backend.open()
        await expectIdle(model, backend)
        #expect(await backend.maxInFlight == 1)
        #expect(shown(model) == 90)
        await backend.openAll()
    }

    @Test func aSecondDragDuringVerificationIsAcceptedAtOnce() async {
        // The owner's report: after one drag the control waited (Verifying… disabled it). Now it moves again.
        // An hour-long verify delay keeps the first write in Verifying… for as long as the test needs.
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend, verifyDelay: Self.hour)
        model.set(.brightness, 30, on: lamp)
        model.release(.brightness, 30, on: lamp)
        await held(backend, [30])
        await backend.open()
        await until("Verifying… 30") { model.state(of: .brightness, on: lamp) == .verifying(expected: 30) }
        model.set(.brightness, 70, on: lamp)
        #expect(shown(model) == 70)
        await held(backend, [30, 70])
        // Release on the value in flight: not sent twice.
        model.release(.brightness, 70, on: lamp)
        await backend.open()
        await until("Verifying… 70") { model.state(of: .brightness, on: lamp) == .verifying(expected: 70) }
        #expect(await backend.started == [30, 70])
        model.stop()
        await expectIdle(model, backend)
        await backend.openAll()
    }

    @Test func releaseSendsTheFinalValueOnlyWhenItWasNotAlreadySent() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.set(.brightness, 40, on: lamp)
        await held(backend, [40])
        await backend.open()
        // Release on the value this gesture already sent: nothing is queued (a queued write would be held at the
        // gate and the model could not go idle).
        model.release(.brightness, 40, on: lamp)
        await expectIdle(model, backend)
        #expect(await backend.started == [40])
        // A release that is a gesture of its own, on a value not sent: it goes out.
        model.release(.brightness, 45, on: lamp)
        await held(backend, [40, 45])
        await backend.open()
        await expectIdle(model, backend)
        #expect(await backend.started == [40, 45])
        await backend.openAll()
    }

    @Test func aValueSentInAnEarlierDragIsWrittenAgainAfterTheDeviceMoved() async {
        // Review 2026-11-05: `lastSent` from a finished drag swallowed a change and release in the same turn.
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.set(.brightness, 40, on: lamp)
        model.release(.brightness, 40, on: lamp)
        await held(backend, [40])
        await backend.open()
        await expectIdle(model, backend)
        // Elsewhere (the Home app, a Flow) the lamp goes to 80.
        echo(model, 80)
        #expect(shown(model) == 80)
        // A keyboard step: change and release in the same main-actor turn.
        model.set(.brightness, 40, on: lamp)
        model.release(.brightness, 40, on: lamp)
        await held(backend, [40, 40])
        await backend.open()
        await expectIdle(model, backend)
        #expect(await backend.started == [40, 40])
        #expect(model.value(of: .brightness, on: lamp) == .number(40))
        #expect(shown(model) == 40)
        await backend.openAll()
    }

    @Test func aFailedWriteRestoresTheReportedValueAndShowsTheError() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.set(.brightness, 90, on: lamp)
        #expect(shown(model) == 90)
        await held(backend, [90])
        // 95 arrives and is released while 90 is in flight; then 90 fails.
        model.set(.brightness, 95, on: lamp)
        model.release(.brightness, 95, on: lamp)
        #expect(shown(model) == 95)
        await backend.open(succeed: false)
        await expectIdle(model, backend)
        #expect(model.state(of: .brightness, on: lamp) == .failed("Device is unreachable."))
        // Back to what the device reports, and the waiting 95 was dropped rather than sent.
        #expect(shown(model) == 60)
        #expect(await backend.started == [90])
        #expect(await backend.written.isEmpty)
        await backend.openAll()
    }

    @Test func stopDuringTheIntervalDropsTheWaitingValueAndShowsTheDevice() async {
        // An hour-long interval: once 10 is written, 20 waits for as long as the test needs.
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend, writeInterval: Self.hour)
        model.set(.brightness, 10, on: lamp)
        await held(backend, [10])
        model.set(.brightness, 20, on: lamp)
        await backend.open()
        await until("the model applied the write of 10") { model.value(of: .brightness, on: lamp) == .number(10) }
        #expect(shown(model) == 20)
        model.stop()
        #expect(model.writesAreIdle)
        #expect(model.displayedValue(of: .brightness, on: lamp) == model.value(of: .brightness, on: lamp))
        #expect(shown(model) == 10)
        #expect(!model.state(of: .brightness, on: lamp).isBusy)
        // The cancelled pump wakes, sees the cancellation and sends nothing.
        await Task.yield()
        #expect(await backend.started == [10])
        await expectIdle(model, backend)
        await backend.openAll()
    }

    @Test func stopWithAWriteInFlightStartsNoVerificationAfterwards() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.set(.brightness, 10, on: lamp)
        await held(backend, [10])
        model.stop()
        #expect(model.writesAreIdle)
        #expect(model.state(of: .brightness, on: lamp) == .idle)
        #expect(shown(model) == 60)
        // The write returns after the stop: the device's value is updated, nothing else starts.
        await backend.open()
        await until("the late write applied") { model.value(of: .brightness, on: lamp) == .number(10) }
        await Task.yield()
        #expect(model.writesAreIdle)
        #expect(model.state(of: .brightness, on: lamp) == .idle)
        #expect(model.displayedValue(of: .brightness, on: lamp) == model.value(of: .brightness, on: lamp))
        await expectIdle(model, backend)
        await backend.openAll()
    }

    @Test func colourTemperatureFollowsTheSameRule() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.set(.colorTemperature, 3000, on: lamp)
        await held(backend, [3000])
        for kelvin in stride(from: 3250.0, through: 5000.0, by: 250.0) {
            model.set(.colorTemperature, .number(kelvin), on: lamp)
            #expect(shown(model, .colorTemperature) == kelvin)
        }
        model.release(.colorTemperature, 5000, on: lamp)
        await backend.open()
        await held(backend, [3000, 5000])
        await backend.open()
        await expectIdle(model, backend)
        #expect(await backend.maxInFlight == 1)
        #expect(await backend.started == [3000, 5000])
        #expect(model.value(of: .colorTemperature, on: lamp) == .number(5000))
        await backend.openAll()
    }
}

/// A main-actor gate: `wait()` suspends until the test calls `open()`, oldest first.
@MainActor
final class TestGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var count: Int {
        waiters.count
    }

    func wait() async {
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        if !waiters.isEmpty {
            waiters.removeFirst().resume()
        }
    }

    func openAll() {
        while !waiters.isEmpty {
            open()
        }
    }
}

@MainActor
struct LatestWinsWriterTests {
    @Test func replacesTheWaitingValueAndKeepsOneInFlight() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        let gate = TestGate()
        var sent: [Int] = []
        var inFlight = 0
        var maxInFlight = 0
        writer.send = { _, value in
            inFlight += 1
            maxInFlight = max(maxInFlight, inFlight)
            await gate.wait()
            sent.append(value)
            inFlight -= 1
            return true
        }
        writer.submit(1, for: "k")
        await until("1 in flight") { gate.count == 1 }
        for value in 2 ... 10 {
            writer.submit(value, for: "k")
        }
        writer.finish(10, for: "k")
        gate.open()
        await until("10 in flight") { gate.count == 1 && sent == [1] }
        gate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 10])
        #expect(maxInFlight == 1)
        gate.openAll()
    }

    @Test func aFailureDropsTheWaitingValue() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        let gate = TestGate()
        var sent: [Int] = []
        writer.send = { _, value in
            await gate.wait()
            sent.append(value)
            return false
        }
        writer.submit(1, for: "k")
        await until("1 in flight") { gate.count == 1 }
        writer.submit(2, for: "k")
        gate.open()
        await until("idle after the failure") { !writer.hasActivePumps }
        #expect(sent == [1])
        // After a failure the same value can be sent again on release.
        writer.finish(1, for: "k")
        #expect(writer.isActive("k"))
        await until("1 in flight again") { gate.count == 1 }
        gate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 1])
        gate.openAll()
    }

    @Test func consecutiveWritesWaitOutTheInterval() async {
        // The interval sleep goes through the `sleep` seam, so the test sees what was asked for and decides when
        // it ends; an hour-long interval means some of it always remains, however loaded the machine.
        let sendGate = TestGate()
        let sleepGate = TestGate()
        var slept: [Duration] = []
        let writer = LatestWinsWriter<String, Int>(interval: .seconds(3600)) { duration in
            slept.append(duration)
            await sleepGate.wait()
        }
        var sent: [Int] = []
        writer.send = { _, value in
            await sendGate.wait()
            sent.append(value)
            return true
        }
        writer.submit(1, for: "k")
        await until("1 in flight") { sendGate.count == 1 }
        writer.submit(2, for: "k")
        sendGate.open()
        await until("the interval sleep") { sleepGate.count == 1 }
        #expect(sent == [1])
        #expect(slept.count == 1)
        #expect(slept.first.map { $0 > .seconds(3500) && $0 <= .seconds(3600) } == true)
        // A newer value during the pause replaces 2: the value is read after the pause.
        writer.submit(3, for: "k")
        sleepGate.open()
        await until("3 in flight") { sendGate.count == 1 }
        sendGate.open()
        await until("idle") { !writer.hasActivePumps }
        #expect(sent == [1, 3])
        sendGate.openAll()
        sleepGate.openAll()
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
        // Same gesture: 7 already went out, so its release sends nothing.
        writer.submit(7, for: "k")
        await until("7 sent") { !writer.hasActivePumps }
        writer.finish(7, for: "k")
        #expect(!writer.hasActivePumps)
        #expect(sent == [7])
        // A new gesture whose change and release land in one turn: the earlier 7 must not swallow it.
        writer.submit(7, for: "k")
        writer.finish(7, for: "k")
        await until("7 sent again") { !writer.hasActivePumps }
        #expect(sent == [7, 7])
        #expect(drained == [7, 7])
    }

    @Test func aCancelledPumpNeverReportsDrained() async {
        let writer = LatestWinsWriter<String, Int>(interval: .zero)
        let gate = TestGate()
        var returned = false
        var drained = 0
        writer.send = { _, _ in
            await gate.wait()
            returned = true
            return true
        }
        writer.drained = { _, _ in drained += 1 }
        writer.submit(1, for: "k")
        await until("1 in flight") { gate.count == 1 }
        writer.cancelAll()
        #expect(!writer.hasActivePumps)
        gate.open()
        await until("the send returned") { returned }
        await Task.yield()
        #expect(drained == 0)
        #expect(!writer.hasActivePumps)
    }
}
