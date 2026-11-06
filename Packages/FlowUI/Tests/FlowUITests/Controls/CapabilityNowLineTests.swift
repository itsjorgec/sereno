// CapabilityNowLineTests — the "Now" line under the Capability field (D-90), state by state: changed, log off, the
// capability left out, no change recorded, the log's answer still pending, unreachable, not reported yet, several
// devices, "Any device", and nothing while HomeKit is connecting.

import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

struct CapabilityNowLineTests {
    private let now = Date(timeIntervalSince1970: 100_000)
    private let lamp = DeviceFixtures.lamp

    private func line(
        _ key: CapabilityNowKey, _ devices: [Device], log: CapabilityNowLog, live: [DeviceID: Date] = [:]
    ) -> String? {
        let snapshot = CapabilityNowSnapshot.make(key: key, devices: devices, liveChangedAt: live)
        return CapabilityNowLine.make(key: key, snapshot: snapshot, log: log, now: now)?.text
    }

    private func changes(_ device: Device, _ changed: [String: Date], excluded: Set<String> = []) -> CapabilityNowLog {
        .loaded([device.id: DeviceLastChanges(deviceID: device.id, changedAt: changed, excluded: excluded)])
    }

    private var brightness: CapabilityNowKey {
        CapabilityNowKey(selection: [lamp.id.rawValue], capability: .brightness)
    }

    @Test("Now 60% · changed 2 min ago")
    func changed() {
        let log = changes(lamp, ["brightness": now.addingTimeInterval(-120)])
        #expect(line(brightness, [lamp], log: log) == "Now 60% \u{00B7} changed 2 min ago")
    }

    @Test("A change seen live is newer than the log's answer")
    func liveChange() {
        let log = changes(lamp, ["brightness": now.addingTimeInterval(-7200)])
        #expect(line(brightness, [lamp], log: log, live: [lamp.id: now]) == "Now 60% \u{00B7} changed just now")
    }

    @Test("Log off, the answer pending, or the capability left out: the line ends after the value")
    func noChangedPart() {
        #expect(line(brightness, [lamp], log: .off) == "Now 60%")
        #expect(line(brightness, [lamp], log: .pending) == "Now 60%")
        let excluded = changes(lamp, ["brightness": now], excluded: ["brightness"])
        #expect(line(brightness, [lamp], log: excluded) == "Now 60%")
    }

    @Test("The log records the capability but holds no change")
    func noChangeRecorded() {
        #expect(line(brightness, [lamp], log: changes(lamp, [:])) == "Now 60% \u{00B7} no change recorded")
    }

    @Test("Unreachable: Last known, never \"changed\"")
    func unreachable() {
        var off = lamp
        off.reachable = false
        let log = changes(off, ["brightness": now])
        #expect(line(brightness, [off], log: log) == "Last known 60%")
    }

    @Test("Not reported yet; not on this device; HomeKit still connecting; no capability")
    func nothingToSay() {
        var fresh = lamp
        fresh.state = [:]
        #expect(line(brightness, [fresh], log: .off) == "Reports nothing yet")
        let lock = CapabilityNowKey(selection: [lamp.id.rawValue], capability: .lock)
        #expect(line(lock, [lamp], log: .off) == nil)
        #expect(line(brightness, [], log: .off) == nil)
        let gone = CapabilityNowKey(selection: ["homekit:GONE:S"], capability: .brightness)
        #expect(line(gone, [lamp], log: .off) == nil)
    }

    @Test("An answered Home with no devices is loaded; an empty list before the answer is not")
    func answeredEmptyHome() {
        let any = CapabilityNowKey(selection: ["any"], capability: .brightness)
        let answered = CapabilityNowSnapshot.make(key: any, devices: [], homeAnswered: true)
        #expect(answered.isLoaded)
        #expect(CapabilityNowLine.make(key: any, snapshot: answered, log: .off, now: now)?.text
            == "No device reports Brightness now")
        let connecting = CapabilityNowSnapshot.make(key: any, devices: [], homeAnswered: false)
        #expect(!connecting.isLoaded)
        #expect(CapabilityNowLine.make(key: any, snapshot: connecting, log: .off, now: now) == nil)
        #expect(CapabilityNowSnapshot.make(key: any, devices: [lamp], homeAnswered: false).isLoaded)
    }

    @Test("Several devices: the spread and the count; the newest change across them")
    func severalDevices() {
        var desk = lamp
        desk.id = DeviceFixtures.id(11)
        desk.state["brightness"] = 40
        let key = CapabilityNowKey(selection: [lamp.id.rawValue, desk.id.rawValue], capability: .brightness)
        let log = CapabilityNowLog.loaded([
            lamp.id: DeviceLastChanges(
                deviceID: lamp.id,
                changedAt: ["brightness": now.addingTimeInterval(-600)],
                excluded: []
            ),
            desk.id: DeviceLastChanges(
                deviceID: desk.id,
                changedAt: ["brightness": now.addingTimeInterval(-60)],
                excluded: []
            ),
        ])
        #expect(line(key, [lamp, desk], log: log) == "Now 40% to 60% on 2 devices \u{00B7} changed 1 min ago")
        let onOff = CapabilityNowKey(selection: key.selection, capability: .onOff)
        #expect(line(onOff, [lamp, desk], log: .off) == "Now On on 2 devices")
        desk.state["on_off"] = false
        #expect(line(onOff, [lamp, desk], log: .off) == "Now 1 Off, 1 On on 2 devices")
    }

    @Test("Any device: the count and the spread")
    func anyDevice() {
        var bath = DeviceFixtures.climate
        bath.reachable = true
        var office = bath
        office.id = DeviceFixtures.id(12)
        office.state["humidity"] = 61
        let key = CapabilityNowKey(selection: ["any"], capability: .humidity)
        #expect(line(key, [lamp, bath, office], log: .off) == "On 2 devices now, from 40% to 61%")
        let motion = CapabilityNowKey(selection: ["any"], capability: .motion)
        #expect(line(motion, [DeviceFixtures.motion], log: .off) == "On 1 device now, all Clear")
        let leak = CapabilityNowKey(selection: ["any"], capability: .leak)
        #expect(line(leak, [lamp], log: .off) == "No device reports Leak now")
    }

    @Test("The key follows only its own device and capability (any device: every device)")
    func follows() {
        #expect(brightness.follows(lamp.id, .brightness))
        #expect(!brightness.follows(lamp.id, .onOff))
        #expect(!brightness.follows(DeviceFixtures.motion.id, .brightness))
        #expect(CapabilityNowKey(selection: ["any"], capability: .motion).follows(DeviceFixtures.motion.id, .motion))
    }
}
