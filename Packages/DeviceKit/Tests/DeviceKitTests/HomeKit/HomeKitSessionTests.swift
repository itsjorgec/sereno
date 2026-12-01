import DeviceKit
import FlowEngine
import Foundation
import Testing

/// ADR 0025 §1–§2: the HomeKit session state machine.
@Suite("HomeKitSession")
struct HomeKitSessionTests {
    typealias Char = HAPCharacteristic

    static let t0 = Date(timeIntervalSince1970: 1000)
    static let t1 = Date(timeIntervalSince1970: 2000)

    static func plug(_ uuid: String, name: String = "Plug", reachable: Bool = true) -> HAPAccessorySnapshot {
        HAP.accessory(uuid, name: name, room: "Office", reachable: reachable, [
            HAP.service("SVC-\(uuid)", HAPService.outlet, [HAP.char(Char.on, true)]),
        ])
    }

    static func id(_ uuid: String) -> DeviceID {
        DeviceID(backend: "homekit", accessory: uuid, service: "SVC-\(uuid)")
    }

    static func stateChanged(_ state: BackendState) -> DeviceEvent {
        .backendStateChanged(backend: "homekit", state: state)
    }

    /// A session that is authorized and has enumerated `accessories`.
    static func connected(_ accessories: [HAPAccessorySnapshot]) -> HomeKitSession {
        var session = HomeKitSession()
        _ = session.handle(.authorizationChanged(.authorized))
        _ = session.handle(.homesUpdated(accessories, homes: [HomeInfo(id: HomeID("H"), name: "Home")], at: t0))
        return session
    }

    @Test func startsDisconnected() {
        let session = HomeKitSession()
        #expect(session.backendState == .disconnected)
        #expect(session.authorization == .notDetermined)
        #expect(session.connectionError == nil)
        #expect(session.health == HomeKitHealth(state: .disconnected, authorization: .notDetermined))
    }

    @Test func notDeterminedThenAuthorizedEnumerates() {
        var session = HomeKitSession()
        #expect(session.handle(.authorizationChanged(.notDetermined)) == [.emit([Self.stateChanged(.connecting)])])
        #expect(session.backendState == .connecting)
        #expect(session.handle(.authorizationChanged(.authorized)) == [.enumerate])
        #expect(session.handle(.authorizationChanged(.authorized)) == [])
    }

    @Test func authorizedFromColdStartEmitsConnecting() {
        var session = HomeKitSession()
        #expect(session.handle(.authorizationChanged(.authorized)) == [
            .emit([Self.stateChanged(.connecting)]), .enumerate,
        ])
    }

    @Test func firstEnumerationAddsEveryDeviceAndSubscribes() {
        var session = HomeKitSession()
        _ = session.handle(.authorizationChanged(.authorized))
        let effects = session.handle(.homesUpdated(
            [Self.plug("A"), Self.plug("B", reachable: false)],
            homes: [HomeInfo(id: HomeID("H"), name: "Home")],
            at: Self.t0
        ))
        let devices = [Self.plug("A"), Self.plug("B", reachable: false)].flatMap { HomeKitMapping.devices(from: $0) }
        #expect(effects == [
            .emit([Self.stateChanged(.connected), .deviceAdded(devices[0]), .deviceAdded(devices[1])]),
            .subscribeAll,
        ])
        #expect(session.backendState == .connected)
        #expect(session.devices.count == 2)
        #expect(session.health.homeName == "Home")
        #expect(session.health.reachableCount == 1)
        #expect(session.health.unreachableCount == 1)
    }

    @Test func reloadDiffsAddedRemovedChangedAndReachability() throws {
        var session = Self.connected([Self.plug("A"), Self.plug("B"), Self.plug("C"), Self.plug("D")])
        let reload = [
            Self.plug("B", name: "Desk Plug"),
            Self.plug("C", reachable: false),
            Self.plug("D"),
            Self.plug("E"),
        ]
        let effects = session.handle(.homesUpdated(
            reload,
            homes: [HomeInfo(id: HomeID("H"), name: "Home")],
            at: Self.t1
        ))
        let renamed = try #require(HomeKitMapping.devices(from: reload[0]).first)
        let added = try #require(HomeKitMapping.devices(from: reload[3]).first)
        #expect(effects == [
            .emit([
                .deviceRemoved(Self.id("A")),
                .deviceAdded(renamed),
                .reachabilityChanged(device: Self.id("C"), reachable: false, at: Self.t1),
                .deviceAdded(added),
            ]),
            .subscribeAll,
            .reconcile([Self.id("B"), Self.id("C"), Self.id("D")]),
        ])
        #expect(session.devices[Self.id("B")]?.name == "Desk Plug")
        #expect(session.devices[Self.id("A")] == nil)
    }

    @Test func reloadRemovesInIdOrderAndKeepsFirstDuplicate() {
        var roomless = Self.plug("C")
        roomless.room = nil
        var session = Self.connected([Self.plug("B"), Self.plug("A"), roomless])
        let duplicate = Self.plug("C", name: "Other")
        let effects = session.handle(.homesUpdated([roomless, duplicate], homes: [], at: Self.t1))
        #expect(effects == [
            .emit([.deviceRemoved(Self.id("A")), .deviceRemoved(Self.id("B"))]),
            .subscribeAll,
            .reconcile([Self.id("C")]),
        ])
        #expect(session.devices[Self.id("C")]?.name == "Plug")
        #expect(session.health.homeName == nil)
    }

    @Test func subscribedRecordsCount() {
        var session = Self.connected([Self.plug("A")])
        #expect(session.handle(.subscribed(count: 7)) == [])
        #expect(session.health.subscriptionCount == 7)
    }

    @Test func backoffDoublesToSixtySecondsAndResetsOnSuccess() {
        var session = Self.connected([Self.plug("A"), Self.plug("B")])
        let delays = (0 ..< 8).map { _ in session.handle(.subscribeFailed(accessory: "A")) }
        #expect(delays == [1, 2, 4, 8, 16, 32, 60, 60].map { [.retry(accessory: "A", after: $0)] })
        #expect(session.retryAttempts(for: "A") == 8)
        #expect(session.health.lastError == "Subscription failed for an accessory; retrying in 60 s")
        #expect(session.handle(.readFailed(accessory: "B")) == [.retry(accessory: "B", after: 1)])
        #expect(session.health.lastError == "Read failed for an accessory; retrying in 1 s")
        #expect(session.handle(.subscribeSucceeded(accessory: "A")) == [])
        #expect(session.retryAttempts(for: "A") == 0)
        #expect(session.handle(.readFailed(accessory: "A")) == [.retry(accessory: "A", after: 1)])
        _ = session.handle(.readSucceeded(accessory: "B"))
        #expect(session.retryAttempts(for: "B") == 0)
        #expect(HomeKitSession.retryDelay(attempt: 0) == 1)
        #expect(HomeKitSession.retryDelay(attempt: 40) == HomeKitSession.maxRetryDelay)
    }

    @Test func reloadForgetsBackoffOfRemovedAccessories() {
        var session = Self.connected([Self.plug("A"), Self.plug("B")])
        _ = session.handle(.subscribeFailed(accessory: "A"))
        _ = session.handle(.subscribeFailed(accessory: "B"))
        _ = session.handle(.homesUpdated(
            [Self.plug("B")],
            homes: [HomeInfo(id: HomeID("H"), name: "Home")],
            at: Self.t1
        ))
        #expect(session.retryAttempts(for: "A") == 0)
        #expect(session.retryAttempts(for: "B") == 1)
    }

    @Test func accessoryReachabilityUpdatesItsDevices() {
        var session = Self.connected([Self.plug("A"), Self.plug("B")])
        #expect(session.handle(.reachabilityChanged(accessory: "A", reachable: false, at: Self.t1)) == [
            .emit([.reachabilityChanged(device: Self.id("A"), reachable: false, at: Self.t1)]),
        ])
        #expect(session.handle(.reachabilityChanged(accessory: "A", reachable: false, at: Self.t1)) == [])
        #expect(session.health.unreachableCount == 1)
        #expect(session.health.reachableCount == 1)
    }

    @Test func eventReceivedStampsHealth() {
        var session = Self.connected([Self.plug("A")])
        #expect(session.handle(.eventReceived(at: Self.t1)) == [])
        #expect(session.health.lastEventAt == Self.t1)
    }

    /// What the adapter does for a notification: the tracker stamps Last seen and may publish nothing (a repeated
    /// value), and the session still counts it, so Settings › HomeKit "Last event" moves with "Last seen".
    @Test func aNotificationThatChangesNothingStillStampsLastEvent() {
        var session = Self.connected([Self.plug("A")])
        var tracker = HomeKitStateTracker()
        tracker.load([HAP.lamp()])
        let ref = HAPCharacteristicRef(
            accessory: "LAMP",
            service: "SVC-LIGHT",
            characteristic: HAPCharacteristic.brightness
        )
        tracker.record(60, for: ref, at: Self.t0)
        #expect(session.health.lastEventAt == nil)
        let events = tracker.characteristicUpdated(60, for: ref, at: Self.t1)
        #expect(events.isEmpty)
        #expect(tracker.lastSeen(HomeKitStateTrackerTests.lamp) == Self.t1)
        _ = session.handle(.eventReceived(at: Self.t1))
        #expect(session.health.lastEventAt == Self.t1)
    }

    @Test func wakeResubscribesAndReconcilesEverything() {
        var session = Self.connected([Self.plug("B"), Self.plug("A")])
        #expect(session.handle(.wake) == [
            .emit([Self.stateChanged(.reconnecting)]),
            .subscribeAll,
            .reconcile([Self.id("A"), Self.id("B")]),
        ])
        #expect(session.backendState == .reconnecting)
        #expect(session.handle(.subscribed(count: 2)) == [.emit([Self.stateChanged(.connected)])])
        #expect(session.backendState == .connected)
    }

    @Test func wakeBeforeEnumerationOrWithNoDevices() {
        var fresh = HomeKitSession()
        _ = fresh.handle(.authorizationChanged(.authorized))
        #expect(fresh.handle(.wake) == [])
        var empty = Self.connected([])
        #expect(empty.handle(.wake) == [.emit([Self.stateChanged(.reconnecting)]), .subscribeAll])
    }

    @Test func deniedDisconnectsWithNotAuthorized() {
        var session = Self.connected([Self.plug("A")])
        _ = session.handle(.subscribed(count: 3))
        _ = session.handle(.subscribeFailed(accessory: "A"))
        #expect(session.handle(.authorizationChanged(.denied(restricted: false))) == [
            .emit([Self.stateChanged(.notAuthorized)]),
        ])
        #expect(session.backendState == .notAuthorized)
        #expect(session.connectionError == .backendUnavailable(backend: "homekit", reason: "not_authorized"))
        #expect(session.connectionError?.code == "backend_unavailable")
        #expect(session.connectionError?.isNotAuthorized == true, "DeviceHub reads it as refused access")
        #expect(session.health.authorization == .denied(restricted: false))
        #expect(session.health.lastError == "HomeKit access was denied")
        #expect(session.health.subscriptionCount == 0)
        #expect(session.retryAttempts(for: "A") == 0)
        #expect(session.handle(.homesUpdated(
            [Self.plug("B")],
            homes: [HomeInfo(id: HomeID("H"), name: "Home")],
            at: Self.t1
        )) == [])
        #expect(session.handle(.wake) == [])
    }

    @Test func restrictedFromColdStart() {
        var session = HomeKitSession(backend: "hk")
        #expect(session.handle(.authorizationChanged(.denied(restricted: true))) == [
            .emit([.backendStateChanged(backend: "hk", state: .notAuthorized)]),
        ])
        #expect(session.backendState == .notAuthorized)
        #expect(session.health.lastError == "HomeKit access is restricted on this Mac")
        #expect(session.connectionError == .backendUnavailable(backend: "hk", reason: "not_authorized"))
        #expect(session.handle(.authorizationChanged(.authorized)) == [
            .emit([.backendStateChanged(backend: "hk", state: .connecting)]), .enumerate,
        ])
    }

    @Test func healthIsCodable() throws {
        var session = Self.connected([Self.plug("A")])
        _ = session.handle(.eventReceived(at: Self.t1))
        _ = session.handle(.authorizationChanged(.denied(restricted: true)))
        let health = session.health
        let decoded = try JSONDecoder().decode(HomeKitHealth.self, from: JSONEncoder().encode(health))
        #expect(decoded == health)
    }
}
