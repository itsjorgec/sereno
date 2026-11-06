// DevicePageLogTests — the device page's device-event-log wiring (D-85): "Changed … ago" / "No change recorded" /
// nothing, a write's state first, the local update on a state event, the re-read on previous / next, leaving a
// capability out and recording it again, and when the menu's log items apply. A fake log, never the real database.

import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

/// A device event log in memory: settings, newest changes per device, and the calls it saw.
actor FakeDeviceLog {
    var recording: DeviceLogRecording?
    var changes: [DeviceID: [String: Date]] = [:]
    var fails = false
    private(set) var reads: [DeviceID] = []
    private(set) var loggedReads: [DeviceID] = []
    private(set) var writes: [(String, Bool)] = []
    private var holdsWrites = false
    private var writeGates: [CheckedContinuation<Void, Never>] = []

    init(recording: DeviceLogRecording?) {
        self.recording = recording
    }

    func set(changes: [String: Date], for id: DeviceID) {
        self.changes[id] = changes
    }

    func setFails(_ fails: Bool) {
        self.fails = fails
    }

    /// From now on every settings write waits until `openWrite()`.
    func holdWrites() {
        holdsWrites = true
    }

    var heldWrites: Int {
        writeGates.count
    }

    func openWrite() {
        if !writeGates.isEmpty {
            writeGates.removeFirst().resume()
        }
    }

    /// A settings write as the database does it: a cancelled task's write does not commit.
    func gatedSetExcluded(_ capability: Capability, _ excluded: Bool) async throws {
        if holdsWrites {
            await withCheckedContinuation { writeGates.append($0) }
        }
        try Task.checkCancellation()
        setExcluded(capability, excluded)
    }

    func lastChanges(_ id: DeviceID) throws -> DeviceLastChanges? {
        reads.append(id)
        if fails {
            throw CocoaError(.fileReadUnknown)
        }
        guard let recording, recording.enabled else { return nil }
        return DeviceLastChanges(deviceID: id, changedAt: changes[id] ?? [:], excluded: recording.excluded)
    }

    func logged(_ id: DeviceID) -> Set<String> {
        loggedReads.append(id)
        return Set((changes[id] ?? [:]).keys)
    }

    func setExcluded(_ capability: Capability, _ excluded: Bool) {
        writes.append((capability.stringValue, excluded))
        if excluded {
            recording?.excluded.insert(capability.stringValue)
        } else {
            recording?.excluded.remove(capability.stringValue)
        }
    }

    nonisolated var access: DeviceLogAccess {
        DeviceLogAccess(
            recording: { await self.recording },
            lastChanges: { try await self.lastChanges($0) },
            loggedCapabilities: { await self.logged($0) },
            setExcluded: { try await self.gatedSetExcluded($0, $1) }
        )
    }
}

@Suite("Device page and the device event log (D-85)")
@MainActor
struct DevicePageLogTests {
    private static let now = Date(timeIntervalSince1970: 10000)
    private let lamp = DeviceFixtures.lamp
    private let motion = DeviceFixtures.motion

    private func model(_ log: FakeDeviceLog) async -> DevicesModel {
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "homekit", devices: DeviceFixtures.all))
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub },
            defaults: UserDefaults(suiteName: "device-log-\(UUID().uuidString)") ?? UserDefaults(),
            clock: { Self.now },
            pollInterval: .milliseconds(5),
            deviceLog: log.access
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    /// The log on, Color temperature left out; the lamp's Brightness changed 2 min ago, On / off never.
    private func standardLog() async -> FakeDeviceLog {
        let log = FakeDeviceLog(recording: DeviceLogRecording(enabled: true, excluded: ["color_temperature"]))
        await log.set(changes: ["brightness": Self.now.addingTimeInterval(-120)], for: lamp.id)
        await log.set(changes: ["motion": Self.now.addingTimeInterval(-7200)], for: motion.id)
        return log
    }

    private func openLamp(_ model: DevicesModel) async {
        model.open(lamp.id)
        await model.pageLogLoaded()
    }

    @Test func theChangedCellReadsChangedNoChangeOrNothing() async {
        let model = await model(standardLog())
        await openLamp(model)
        #expect(model.changedText(of: .brightness, on: lamp.id) == "Changed 2 min ago")
        #expect(model.changedText(of: .onOff, on: lamp.id) == "No change recorded")
        #expect(model.changedText(of: .colorTemperature, on: lamp.id) == nil, "left out of the log: empty")
    }

    @Test func aWritesStateTakesPrecedenceOverTheChangedText() {
        let changed = "Changed 2 min ago"
        #expect(CapabilityRow.changedCellText(.writing, changed: changed, for: .brightness) == "Writing…")
        #expect(CapabilityRow.changedCellText(.verifying(expected: 40), changed: changed, for: .brightness)
            == "Verifying…")
        #expect(CapabilityRow.changedCellText(.idle, changed: changed, for: .brightness) == changed)
        #expect(CapabilityRow.changedCellText(.idle, changed: nil, for: .brightness) == nil)
    }

    @Test func theLogOffShowsNothing() async {
        let log = FakeDeviceLog(recording: DeviceLogRecording(enabled: false, excluded: []))
        await log.set(changes: ["brightness": Self.now], for: lamp.id)
        let model = await model(log)
        await openLamp(model)
        for capability in lamp.capabilities {
            #expect(model.changedText(of: capability, on: lamp.id) == nil)
        }
    }

    @Test func aFailedReadShowsNothing() async {
        let log = await standardLog()
        await log.setFails(true)
        let model = await model(log)
        await openLamp(model)
        #expect(model.changedText(of: .brightness, on: lamp.id) == nil)
        #expect(model.changedText(of: .onOff, on: lamp.id) == nil)
    }

    @Test func aStateEventMovesThatCapabilitysTimeWithoutAnotherRead() async {
        let log = await standardLog()
        let model = await model(log)
        await openLamp(model)
        let reads = await log.reads.count
        model.handle(.stateChanged(device: lamp.id, capability: .onOff, value: false, previous: true, at: Self.now))
        #expect(model.changedText(of: .onOff, on: lamp.id) == "Changed just now")
        model.handle(.stateChanged(
            device: lamp.id, capability: .colorTemperature, value: 3000, previous: 2700, at: Self.now
        ))
        #expect(model.changedText(of: .colorTemperature, on: lamp.id) == nil, "left out: still empty")
        #expect(await log.reads.count == reads)
    }

    @Test func previousAndNextReadTheNewDevice() async {
        let log = await standardLog()
        let model = await model(log)
        model.open(motion.id)
        await model.pageLogLoaded()
        #expect(model.changedText(of: .motion, on: motion.id) == "Changed 2 h ago")
        // Name order: Bedroom Climate, Front Door, Hall Motion, Living Room Lamp.
        model.showNextDevice()
        #expect(model.openedID == lamp.id)
        await model.pageLogLoaded()
        #expect(model.changedText(of: .brightness, on: lamp.id) == "Changed 2 min ago")
        #expect(await log.reads.suffix(2) == [motion.id, lamp.id])
        model.showPreviousDevice()
        await model.pageLogLoaded()
        #expect(await log.reads.last == motion.id)
    }

    @Test func leavingOutAsksFirstThenUpdatesTheCellTheMenuAndTheSetting() async {
        let log = await standardLog()
        let model = await model(log)
        await openLamp(model)
        model.toggleLogExclusion(.brightness)
        #expect(model.exclusionPrompt == .brightness)
        #expect(await log.writes.isEmpty, "nothing is written before Leave out")
        await model.confirmLogExclusion()
        await model.confirmLogExclusion()
        #expect(model.exclusionPrompt == nil)
        #expect(await log.writes.map(\.0) == ["brightness"], "↩ confirms once")
        #expect(await log.writes.first?.1 == true)
        #expect(model.changedText(of: .brightness, on: lamp.id) == nil)
        let state = model.logMenuState(of: .brightness, on: lamp.id)
        #expect(state.isExcluded)
        #expect(DeviceCapabilityMenuItem.leaveOutOfLog.title(for: .brightness, on: lamp, log: state)
            == "Record Brightness in the device event log")

        // Recording it again applies at once, without a confirmation.
        model.toggleLogExclusion(.brightness)
        #expect(model.exclusionPrompt == nil)
        await model.pageLogLoaded()
        #expect(await log.writes.last?.0 == "brightness")
        #expect(await log.writes.last?.1 == false)
        #expect(model.changedText(of: .brightness, on: lamp.id) == "Changed 2 min ago")
        #expect(!model.logMenuState(of: .brightness, on: lamp.id).isExcluded)
    }

    @Test func recordingAgainSurvivesAPageRefresh() async {
        // Review 2026-11-05: "Record again" ran as the page's log read, so a refresh cancelled it before it committed.
        let log = await standardLog()
        await log.holdWrites()
        let model = await model(log)
        await openLamp(model)
        let reads = await log.reads.count
        model.toggleLogExclusion(.colorTemperature)
        await until("the write is held") { await log.heldWrites == 1 }
        model.refreshPageLog()
        await log.openWrite()
        await model.pageLogLoaded()
        #expect(model.notice == nil)
        #expect(await log.writes.map { "\($0.0) \($0.1)" } == ["color_temperature false"])
        #expect(!model.logMenuState(of: .colorTemperature, on: lamp.id).isExcluded)
        #expect(model.changedText(of: .colorTemperature, on: lamp.id) == "No change recorded")
        #expect(await log.reads.count > reads + 1, "the page re-read the log after the write")
    }

    @Test func recordingAgainSurvivesLeavingTheSection() async {
        let log = await standardLog()
        await log.holdWrites()
        let model = await model(log)
        await openLamp(model)
        model.toggleLogExclusion(.colorTemperature)
        await until("the write is held") { await log.heldWrites == 1 }
        model.stop()
        let reads = await log.reads.count
        await log.openWrite()
        await model.pageLogLoaded()
        #expect(model.notice == nil)
        #expect(await log.writes.map { "\($0.0) \($0.1)" } == ["color_temperature false"])
        #expect(!model.logMenuState(of: .colorTemperature, on: lamp.id).isExcluded)
        #expect(await log.reads.count == reads, "no read after the section was left")
    }

    @Test func cancelLeavesTheSettingAlone() async {
        let log = await standardLog()
        let model = await model(log)
        await openLamp(model)
        model.toggleLogExclusion(.onOff)
        model.cancelLogExclusion()
        await model.confirmLogExclusion()
        #expect(await log.writes.isEmpty)
        #expect(model.changedText(of: .onOff, on: lamp.id) == "No change recorded")
    }

    @Test func theMenuWhileTheLogIsOn() async {
        let model = await model(standardLog())
        await openLamp(model)
        let state = model.logMenuState(of: .onOff, on: lamp.id)
        #expect(DeviceCapabilityMenuItem.shown(in: state) == [.createFlow, .viewHistory, .leaveOutOfLog, .copyID])
        #expect(DeviceCapabilityMenuItem.leaveOutOfLog.title(for: .onOff, on: lamp, log: state)
            == "Leave out of the device event log…")
    }

    @Test func theMenuWhileTheLogIsOffOffersHistoryOnlyWhereRowsExist() async {
        let log = FakeDeviceLog(recording: DeviceLogRecording(enabled: false, excluded: []))
        await log.set(changes: ["brightness": Self.now], for: lamp.id)
        let model = await model(log)
        await openLamp(model)
        #expect(DeviceCapabilityMenuItem.shown(in: model.logMenuState(of: .brightness, on: lamp.id))
            == [.createFlow, .viewHistory, .copyID])
        #expect(DeviceCapabilityMenuItem.shown(in: model.logMenuState(of: .onOff, on: lamp.id))
            == [.createFlow, .copyID])
    }

    @Test func noLogAtAllShowsOnlyCreateAndCopy() async {
        let model = await model(FakeDeviceLog(recording: nil))
        await openLamp(model)
        #expect(DeviceCapabilityMenuItem.shown(in: model.logMenuState(of: .brightness, on: lamp.id))
            == [.createFlow, .copyID])
        #expect(DeviceCapabilityMenuItem.shown(in: DeviceLogMenuState()) == [.createFlow, .copyID])
    }

    @Test func theConfirmationSaysItAppliesToEveryDevice() {
        let message = DeviceLogExclusionWording.message("Brightness", device: "Living Room Lamp")
        #expect(DeviceLogExclusionWording.title("Brightness") == "Leave Brightness out of the device event log?")
        #expect(message.contains("every device"))
        #expect(message.contains("until retention removes it"))
        #expect(DeviceLogExclusionWording.confirm == "Leave out")
    }
}
