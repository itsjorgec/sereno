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

/// Waits until `condition` holds; after `testWaitLimit` records an issue naming what never happened and returns
/// `false`.
@MainActor
@discardableResult
func until(
    _ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + testWaitLimit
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
    /// When set, every read waits at its own gate until `openRead()`.
    private let holdsReads: Bool
    private var readGates: [CheckedContinuation<Void, Never>] = []

    init(devices: [Device], holdsReads: Bool = false) {
        devicesByID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        self.holdsReads = holdsReads
    }

    /// Reads waiting at the read gate.
    var heldReads: Int {
        readGates.count
    }

    /// Lets the oldest held read return the device's value as it is then.
    func openRead() {
        if !readGates.isEmpty {
            readGates.removeFirst().resume()
        }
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
        while !readGates.isEmpty {
            openRead()
        }
    }

    func connect() async throws {}
    func devices() async throws -> [Device] {
        Array(devicesByID.values)
    }

    func read(_ device: DeviceID, _ cap: Capability) async throws -> JSONValue {
        if holdsReads {
            await withCheckedContinuation { readGates.append($0) }
        }
        return devicesByID[device]?.value(of: cap) ?? .null
    }

    func write(_ device: DeviceID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue {
        started.append(value)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        let succeed = await withCheckedContinuation { gates.append($0) }
        inFlight -= 1
        guard succeed else { throw DeviceError.unreachable(device) }
        devicesByID[device]?.state[cap.stringValue] = value
        written.append(value)
        return value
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

    @Test func stopDuringTheIntervalDropsTheWaitingValueOfADragNotReleasedAndShowsTheDevice() async {
        // An hour-long interval: once 10 is written, 20 waits for as long as the test needs. The drag is still
        // open (no release), so leaving the section may drop 20; a released value is sent (next test).
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend, writeInterval: Self.hour)
        model.set(.brightness, 10, on: lamp)
        await held(backend, [10])
        model.set(.brightness, 20, on: lamp)
        await backend.open()
        await until("the model applied the write of 10") { model.value(of: .brightness, on: lamp) == .number(10) }
        #expect(shown(model) == 20)
        model.stop()
        #expect(model.pending.isEmpty)
        await until("the paused pump ended") { model.writesAreIdle }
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
        #expect(model.pending.isEmpty)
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

    @Test func anEchoDuringTheReadBackStillReleasesTheShownValue() async {
        // Review 2026-11-05: the adapter publishes `stateChanged` just before its read returns. That verified the
        // write while the read-back was in flight, and the shown value then stayed on the asked-for one for good.
        let backend = GatedBackend(devices: DeviceFixtures.all, holdsReads: true)
        let model = await model(backend)
        model.set(.brightness, 30, on: lamp)
        model.release(.brightness, 30, on: lamp)
        await held(backend, [30])
        await backend.open()
        await until("the read-back is held") { await backend.heldReads == 1 }
        #expect(model.state(of: .brightness, on: lamp) == .verifying(expected: 30))
        echo(model, 30)
        #expect(model.state(of: .brightness, on: lamp) == .verified(value: 30))
        await backend.openRead()
        await expectIdle(model, backend)
        #expect(model.state(of: .brightness, on: lamp) == .verified(value: 30))
        // A later change at the wall shows.
        echo(model, 45)
        #expect(shown(model) == 45)
        await backend.openAll()
    }

    @Test func leavingRightAfterReleaseStillSendsTheReleasedValueOnce() async {
        // Review 2026-11-05: release on 80 while 63 is in flight, then leave the section within the write's
        // latency. D-96: the final value is always sent on release. It goes out unreported, once.
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.set(.brightness, 63, on: lamp)
        await held(backend, [63])
        model.set(.brightness, 80, on: lamp)
        model.release(.brightness, 80, on: lamp)
        model.stop()
        #expect(model.pending.isEmpty)
        #expect(shown(model) == 60)
        #expect(model.state(of: .brightness, on: lamp) == .idle)
        await backend.open()
        await held(backend, [63, 80])
        #expect(model.state(of: .brightness, on: lamp) == .idle, "nothing reports a write after stop")
        await backend.open()
        await expectIdle(model, backend)
        #expect(await backend.started == [63, 80])
        #expect(await backend.written == [63, 80])
        #expect(await backend.maxInFlight == 1)
        #expect(model.value(of: .brightness, on: lamp) == .number(80))
        #expect(model.state(of: .brightness, on: lamp) == .idle)
        await backend.openAll()
    }

    @Test func comingBackWhileAReleasedValueIsStillSendingReportsTheNewDrag() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.set(.brightness, 63, on: lamp)
        model.release(.brightness, 63, on: lamp)
        await held(backend, [63])
        model.stop()
        model.start()
        await model.waitUntilLoaded()
        // 63 is still in flight: the new value waits for it (one in flight), then goes out reported.
        model.set(.brightness, 90, on: lamp)
        model.release(.brightness, 90, on: lamp)
        #expect(shown(model) == 90)
        await backend.open()
        await held(backend, [63, 90])
        #expect(model.state(of: .brightness, on: lamp) == .writing)
        await backend.open()
        await expectIdle(model, backend)
        #expect(await backend.maxInFlight == 1)
        #expect(model.state(of: .brightness, on: lamp) == .verified(value: 90))
        #expect(shown(model) == 90)
        await backend.openAll()
    }

    @Test func aFailedWriteLeftBehindByNavigationStillSendsTheNewerValue() async {
        // Review 2026-11-05: 50 in flight on a slow device; ⌘] then ⌘[; drag to 60; 50 fails. The failure's status
        // was cleared by the navigation, so it shows nothing, and the 60 the user asked for since is still sent.
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.open(lamp)
        model.set(.brightness, 50, on: lamp)
        model.release(.brightness, 50, on: lamp)
        await held(backend, [50])
        model.open(DeviceFixtures.motion.id)
        model.open(lamp)
        model.set(.brightness, 60, on: lamp)
        model.release(.brightness, 60, on: lamp)
        #expect(shown(model) == 60)
        await backend.open(succeed: false)
        await held(backend, [50, 60])
        #expect(shown(model) == 60)
        #expect(model.state(of: .brightness, on: lamp) == .writing)
        await backend.open()
        await expectIdle(model, backend)
        #expect(await backend.written == [60])
        #expect(model.state(of: .brightness, on: lamp) == .verified(value: 60))
        #expect(shown(model) == 60)
        await backend.openAll()
    }

    @Test func aFailedWriteLeftBehindByNavigationWithNothingNewerShowsTheDevice() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.open(lamp)
        model.set(.brightness, 50, on: lamp)
        await held(backend, [50])
        model.open(DeviceFixtures.motion.id)
        model.open(lamp)
        await backend.open(succeed: false)
        await expectIdle(model, backend)
        #expect(model.state(of: .brightness, on: lamp) == .idle)
        #expect(shown(model) == 60)
    }

    @Test func navigatingAwayCancelsAWaitingVerification() async {
        // The verification of a device no longer shown is cancelled, not left sleeping in `confirmTasks` (where it
        // also kept a skipped release's value on screen).
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend, verifyDelay: Self.hour)
        model.open(lamp)
        model.set(.brightness, 30, on: lamp)
        model.release(.brightness, 30, on: lamp)
        await held(backend, [30])
        await backend.open()
        await until("Verifying… 30") { model.state(of: .brightness, on: lamp) == .verifying(expected: 30) }
        model.open(DeviceFixtures.motion.id)
        model.open(lamp)
        await expectIdle(model, backend)
        // A new drag after coming back writes and verifies as before.
        model.set(.brightness, 30, on: lamp)
        await held(backend, [30, 30])
        await backend.open()
        model.release(.brightness, 30, on: lamp)
        await until("Verifying… 30 again") { model.state(of: .brightness, on: lamp) == .verifying(expected: 30) }
        model.stop()
        await expectIdle(model, backend)
        await backend.openAll()
    }

    @Test func aWriteFailureLogsNoDeviceID() {
        let description = DevicesModel.logDescription(of: DeviceError.unreachable(lamp))
        #expect(description == "device_unreachable")
        #expect(!description.contains(lamp.accessory))
        #expect(DevicesModel.logDescription(of: WriteBoom(detail: "secret")) == "WriteBoom")
    }

    private struct WriteBoom: Error {
        let detail: String
    }
}
