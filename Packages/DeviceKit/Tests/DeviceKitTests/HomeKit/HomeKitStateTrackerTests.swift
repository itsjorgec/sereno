import DeviceKit
import FlowEngine
import Foundation
import Testing

/// ADR 0025 §1–§2: notification routing and reconcile-by-diff behind `HomeKitAdapter`.
@Suite("HomeKitStateTracker")
struct HomeKitStateTrackerTests {
    typealias Char = HAPCharacteristic

    static let t0 = Date(timeIntervalSince1970: 1000)
    static let lamp = DeviceID(backend: "homekit", accessory: "LAMP", service: "SVC-LIGHT")
    static let button = DeviceID(backend: "homekit", accessory: "BTN", service: "SVC-BTN")

    static func ref(_ characteristic: String, accessory: String = "LAMP", service: String = "SVC-LIGHT")
        -> HAPCharacteristicRef
    {
        HAPCharacteristicRef(accessory: accessory, service: service, characteristic: characteristic)
    }

    static let switchAccessory = HAP.accessory("BTN", name: "Button", room: nil, [
        HAP.service("SVC-BTN", HAPService.statelessProgrammableSwitch, [
            HAP.char(Char.programmableSwitchEvent, .null, readable: false),
        ]),
    ])

    static func loaded(_ accessories: [HAPAccessorySnapshot] = [HAP.lamp()]) -> HomeKitStateTracker {
        var tracker = HomeKitStateTracker()
        tracker.load(accessories)
        return tracker
    }

    @Test func loadSeedsStateFromTheSnapshot() {
        let tracker = Self.loaded()
        #expect(tracker.accessoryIDs == ["LAMP"])
        #expect(tracker.state(of: Self.lamp) == ["on_off": true, "brightness": 60, "color_temperature": 2703])
        #expect(tracker.lastKnownValue(Self.lamp, .brightness) == 60)
        #expect(tracker.value(of: Self.lamp, .onOff) == true)
        #expect(tracker.value(of: Self.lamp, .lock) == nil)
    }

    @Test func notificationPublishesOnlyChanges() {
        var tracker = Self.loaded()
        let events = tracker.characteristicUpdated(80, for: Self.ref(Char.brightness), at: Self.t0)
        #expect(events == [.stateChanged(
            device: Self.lamp,
            capability: .brightness,
            value: 80,
            previous: 60,
            at: Self.t0
        )])
        #expect(tracker.characteristicUpdated(80, for: Self.ref(Char.brightness), at: Self.t0).isEmpty)
        #expect(tracker.characteristicUpdated(.null, for: Self.ref(Char.brightness), at: Self.t0).isEmpty)
    }

    @Test func lastSeenIsNilUntilAValueIsReadOrNotified() {
        var tracker = Self.loaded()
        #expect(tracker.lastSeen(Self.lamp) == nil)
        tracker.record(75, for: Self.ref(Char.brightness))
        #expect(tracker.lastSeen(Self.lamp) == nil)
        tracker.record(.null, for: Self.ref(Char.brightness), at: Self.t0)
        #expect(tracker.lastSeen(Self.lamp) == nil)
    }

    @Test func aBaselineReadStampsLastSeen() {
        var tracker = Self.loaded()
        tracker.record(75, for: Self.ref(Char.brightness), at: Self.t0)
        #expect(tracker.lastSeen(Self.lamp) == Self.t0)
    }

    @Test func everyNotificationStampsLastSeenEvenWithoutAChange() {
        var tracker = Self.loaded()
        tracker.record(60, for: Self.ref(Char.brightness), at: Self.t0)
        let later = Self.t0.addingTimeInterval(30)
        #expect(tracker.characteristicUpdated(60, for: Self.ref(Char.brightness), at: later).isEmpty)
        #expect(tracker.lastSeen(Self.lamp) == later)
        // An older timestamp never moves it backwards.
        tracker.record(60, for: Self.ref(Char.brightness), at: Self.t0)
        #expect(tracker.lastSeen(Self.lamp) == later)
    }

    @Test func lastSeenSurvivesAReloadOnlyForDevicesThatRemain() {
        var tracker = Self.loaded([HAP.lamp(), Self.switchAccessory])
        tracker.record(75, for: Self.ref(Char.brightness), at: Self.t0)
        tracker.load([HAP.lamp()])
        #expect(tracker.lastSeen(Self.lamp) == Self.t0)
        #expect(tracker.lastSeen(Self.button) == nil)
    }

    @Test func notificationNormalisesThroughTheBinding() {
        var tracker = Self.loaded()
        let events = tracker.characteristicUpdated(0, for: Self.ref(Char.on.lowercased()), at: Self.t0)
        #expect(events == [.stateChanged(
            device: Self.lamp,
            capability: .onOff,
            value: false,
            previous: true,
            at: Self.t0
        )])
    }

    @Test func unknownCharacteristicIsIgnored() {
        var tracker = Self.loaded()
        #expect(tracker.characteristicUpdated(1, for: Self.ref("FFFF"), at: Self.t0).isEmpty)
        #expect(tracker.characteristicUpdated(1, for: Self.ref(Char.on, accessory: "NOPE"), at: Self.t0).isEmpty)
    }

    @Test func buttonPublishesEveryPress() {
        var tracker = Self.loaded([Self.switchAccessory])
        let ref = Self.ref(Char.programmableSwitchEvent, accessory: "BTN", service: "SVC-BTN")
        let first = tracker.characteristicUpdated(0, for: ref, at: Self.t0)
        let second = tracker.characteristicUpdated(0, for: ref, at: Self.t0)
        let press: JSONValue = ["press": "single"]
        #expect(first == [.stateChanged(
            device: Self.button,
            capability: .button,
            value: press,
            previous: nil,
            at: Self.t0
        )])
        #expect(second == [.stateChanged(
            device: Self.button,
            capability: .button,
            value: press,
            previous: press,
            at: Self.t0
        )])
    }

    @Test func reloadKeepsLastKnownSoReconcileFindsMissedTransitions() {
        var tracker = Self.loaded()
        tracker.load([HAP.lamp(brightness: 25)])
        #expect(tracker.lastKnownValue(Self.lamp, .brightness) == 60)
        let events = tracker.reconcile([Self.lamp], at: Self.t0)
        #expect(events == [.stateChanged(
            device: Self.lamp,
            capability: .brightness,
            value: 25,
            previous: 60,
            at: Self.t0
        )])
        #expect(tracker.reconcile([Self.lamp], at: Self.t0).isEmpty)
    }

    @Test func recordedReadsAreReconciled() {
        var tracker = Self.loaded()
        #expect(tracker.record(10, for: Self.ref(Char.brightness)) == [Self.lamp])
        #expect(tracker.record(10, for: Self.ref("FFFF")) == [])
        let events = tracker.reconcile(
            [Self.lamp, DeviceID(backend: "homekit", accessory: "X", service: "Y")],
            at: Self.t0
        )
        #expect(events == [.stateChanged(
            device: Self.lamp,
            capability: .brightness,
            value: 10,
            previous: 60,
            at: Self.t0
        )])
    }

    @Test func loadReportsNewDevicesAndSeedIsSilent() {
        var tracker = HomeKitStateTracker()
        #expect(tracker.load([HAP.lamp(brightness: .null)]) == [Self.lamp])
        #expect(tracker.lastKnownValue(Self.lamp, .brightness) == nil)
        tracker.record(40, for: Self.ref(Char.brightness))
        tracker.seed([Self.lamp, Self.button])
        #expect(tracker.lastKnownValue(Self.lamp, .brightness) == 40)
        #expect(tracker.reconcile([Self.lamp], at: Self.t0).isEmpty)
        #expect(tracker.snapshots.map(\.uuid) == ["LAMP"])
        #expect(tracker.load([HAP.lamp(), Self.switchAccessory]) == [Self.button])
    }

    @Test func reloadDropsVanishedDevices() {
        var tracker = Self.loaded()
        tracker.load([])
        #expect(tracker.mappedDevice(Self.lamp) == nil)
        #expect(tracker.lastKnownValue(Self.lamp, .brightness) == nil)
        #expect(tracker.state(of: Self.lamp).isEmpty)
    }

    @Test func subscriptionTargetsSkipNonNotifyingCharacteristics() {
        let quiet = HAP.accessory("LAMP", [
            HAP.service("SVC-LIGHT", HAPService.light, [
                HAP.char(Char.on, true), HAP.char(Char.brightness, 5, notifies: false),
            ]),
        ])
        let tracker = Self.loaded([quiet])
        #expect(tracker.subscriptionTargets(accessory: "LAMP") == [Self.ref(Char.on)])
        #expect(tracker.subscriptionTargets(accessory: "NOPE").isEmpty)
    }

    @Test func readTargetsFollowTheBinding() {
        let tracker = Self.loaded()
        #expect(tracker.readTargets(Self.lamp, .brightness) == [Self.ref(Char.brightness)])
        #expect(tracker.readTargets(Self.lamp).count == 3)
        #expect(tracker.readTargets(Self.button).isEmpty)
    }

    @Test func reachabilityUpdatesTheSnapshot() {
        var tracker = Self.loaded()
        tracker.setReachable(false, accessory: "LAMP")
        #expect(tracker.accessory("LAMP")?.isReachable == false)
    }
}
