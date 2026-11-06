// InspectorReviewFixTests — the Flow inspector's seams an independent review found open (2026-11-05): a reload while
// the device log is being read still ends with "changed … ago"; the watch behind "Set to" and "Fires when" always
// returns to zero; the trigger's value row keeps its text field while an older value is typed over; and the Home
// having answered (connected, empty or access denied) ends "Loading devices…".

import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@MainActor
@Suite("Inspector review fixes")
struct InspectorReviewFixTests {
    private let lamp = DeviceFixtures.lamp
    private let motion = DeviceFixtures.motion

    private var key: CapabilityNowKey {
        CapabilityNowKey(selection: [lamp.id.rawValue], capability: .brightness)
    }

    // MARK: - The log read survives a reload (finding 2)

    @Test("A reload while the log is read ends with the log answered, so \"changed\" shows")
    func reloadDuringLogRead() async throws {
        let data = InspectorData(coalesce: .seconds(60))
        data.replace([lamp, motion])
        let gate = Gate()
        let then = Date(timeIntervalSinceNow: -3600)
        data.lastChanges = { [lamp] _ in
            await gate.wait()
            return [lamp.id: DeviceLastChanges(deviceID: lamp.id, changedAt: ["brightness": then], excluded: [])]
        }
        let (stream, continuation) = AsyncStream<DeviceEvent>.makeStream()
        let following = Task { await data.follow(stream) }
        data.nowFeed.watch(key)
        try await UITest.waitUntil("the log read has started") { await gate.isWaiting }
        // The inspector's task ends (a reload) while the read is in flight, then the next load lists the Home.
        continuation.finish()
        await following.value
        data.replace([lamp, motion])
        await gate.open()
        try await UITest.waitUntil("the log's answer after the reload") {
            data.nowFeed.line(for: key, now: Date())?.changed == "changed 1 h ago"
        }
        data.nowFeed.unwatch(key)
    }

    // MARK: - The Now watch returns to zero (finding 5)

    @Test("The watch behind Set to and Fires when releases exactly what it watched")
    func watchReturnsToZero() {
        let feed = InspectorNowFeed()
        let other = CapabilityNowKey(selection: [lamp.id.rawValue], capability: .onOff)
        var watch = NowFeedWatch()
        watch.show(key, on: feed)
        watch.show(key, on: feed)
        #expect(feed.followed == [key], "showing the same key twice watches it once")
        watch.show(other, on: feed)
        #expect(feed.followed == [other], "a new key releases the old one")
        watch.show(nil, on: feed)
        #expect(feed.followed.isEmpty, "no sentence any more: nothing watched")
        watch.show(key, on: feed)
        watch.hide(on: feed)
        #expect(feed.followed.isEmpty, "hidden: nothing watched")
        watch.hide(on: feed)
        #expect(feed.followed.isEmpty)
        var lineToo = NowFeedWatch()
        lineToo.show(key, on: feed)
        watch.show(key, on: feed)
        watch.hide(on: feed)
        #expect(feed.followed == [key], "the Now line's own watch stays")
        lineToo.hide(on: feed)
        #expect(feed.followed.isEmpty)
    }

    // MARK: - The value row keeps its control while typed over (finding 6)

    private let action = ActionID()

    private func trigger(_ condition: String, _ value: JSONValue?) -> [String: JSONValue] {
        var config: [String: JSONValue] = [
            "device_id": .string(DeviceFixtures.climate.id.rawValue), "capability": "humidity",
            "condition": .string(condition),
        ]
        config["value"] = value
        return config
    }

    @Test("An older template threshold stays a text field while \"6\" is typed over it")
    func thresholdStaysText() throws {
        let appeared = DeviceEventValueStyle.current(
            remembered: nil, action: action, config: trigger("greater_than", "{{ limit }}")
        )
        #expect(appeared.asText)
        let typed = trigger("greater_than", 6)
        let style = DeviceEventValueStyle.current(remembered: appeared, action: action, config: typed)
        #expect(style.asText, "the stored value is now a number, the field stays text")
        let row = try #require(ActionSchemas.visibleFields(for: .deviceEvent, config: typed, valueAsText: style.asText)
            .first { $0.key == "value" })
        #expect(row.kind == .text)
        #expect(
            ActionSchemas.visibleFields(for: .deviceEvent, config: typed).first { $0.key == "value" }?.kind
                == .number(unit: "%"),
            "shown afresh, a number gets the number field"
        )
        let fresh = DeviceEventValueStyle.current(remembered: nil, action: action, config: typed)
        #expect(!fresh.asText, "the row appearing again decides again")
        let otherCondition = DeviceEventValueStyle.current(
            remembered: style, action: action, config: trigger("less_than", 6)
        )
        #expect(!otherCondition.asText, "a new condition decides again")
        let otherStep = DeviceEventValueStyle.current(remembered: style, action: ActionID(), config: typed)
        #expect(!otherStep.asText, "another step decides again")
    }

    @Test("A number threshold turns to text only when the stored value needs it, never back while edited")
    func numberTurnsToTextOnlyWhenNeeded() {
        let appeared = DeviceEventValueStyle.current(
            remembered: nil,
            action: action,
            config: trigger("greater_than", 60)
        )
        #expect(!appeared.asText)
        #expect(!DeviceEventValueStyle.current(
            remembered: appeared, action: action, config: trigger("greater_than", 61)
        ).asText)
        let undone = DeviceEventValueStyle.current(
            remembered: appeared, action: action, config: trigger("greater_than", "{{ limit }}")
        )
        #expect(undone.asText, "an undo that brings back a template shows it")
    }

    @Test("A Range typed as text stays text once it reads as a pair")
    func rangeStaysText() throws {
        let appeared = DeviceEventValueStyle.current(
            remembered: nil, action: action, config: trigger("between", "{{ low }} to 60")
        )
        #expect(appeared.asText)
        let typed = trigger("between", [40, 60])
        let style = DeviceEventValueStyle.current(remembered: appeared, action: action, config: typed)
        #expect(style.asText)
        let range = try #require(ActionSchemas.visibleFields(for: .deviceEvent, config: typed, valueAsText: true)
            .first { $0.key == "value" })
        #expect(InspectorFieldRow.wiring(of: range, in: typed, valueAsText: style.asText) == .standard)
        #expect(InspectorFieldRow.wiring(of: range, in: typed) == .numberPair, "shown afresh: the two fields")
        #expect(!DeviceEventValueStyle.current(remembered: nil, action: action, config: trigger("between", nil)).asText)
    }

    // MARK: - The Home has answered (finding 7)

    @Test("Connected with no devices, or access refused, ends Loading devices")
    func homeAnsweredEvents() {
        for state in [BackendState.connected, .notAuthorized, .disconnected] {
            let data = InspectorData(coalesce: .seconds(60))
            #expect(!data.isHomeLoaded)
            data.handle(.backendStateChanged(backend: DeviceKit.homeKitBackendID, state: .connecting))
            data.flush()
            #expect(!data.isHomeLoaded, "connecting has not answered")
            data.handle(.backendStateChanged(backend: DeviceKit.homeKitBackendID, state: state))
            data.flush()
            #expect(data.isHomeLoaded, "\(state)")
            #expect(data.devices.isEmpty)
        }
        #expect(!InspectorData.hasAnswered(.disconnected, failed: false), "never asked")
        #expect(InspectorData.hasAnswered(.reconnecting, failed: false))
        #expect(!InspectorData.hasAnswered(nil, failed: false))
    }

    @Test("Loading from a runtime whose Home has connected with no devices knows the Home answered")
    func homeAnsweredOnLoad() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        try await UITest.waitUntil("HomeKit connected") {
            await runtime.deviceHub?.backendState(DeviceKit.homeKitBackendID) == .connected
        }
        let data = InspectorData(coalesce: .milliseconds(1))
        let task = Task { await data.load(runtime: runtime, flow: UITest.chain()) }
        try await UITest.waitUntil("the Home answered") { data.isHomeLoaded }
        #expect(data.devices.isEmpty)
        task.cancel()
        await runtime.stop()
    }

    @Test("Once the Home answered, a stored device reads No longer in this Home and the picker is empty, not loading")
    func answeredHomeWording() {
        let id = lamp.id.rawValue
        let loading = DeviceFieldDisplay.make(selection: [id], devices: [])
        #expect(loading.title == DeviceFieldText.loading)
        let gone = DeviceFieldDisplay.make(selection: [id], devices: [], homeLoaded: true)
        #expect(gone.title == DeviceFieldText.unnamedGone && gone.line?.text == DeviceFieldText.goneLine)
        let named = DeviceFieldDisplay.make(
            selection: [id], devices: [], homeLoaded: true, lastKnownName: { _ in "Hall Lamp" }
        )
        #expect(named.title == "Hall Lamp" && named.detail == DeviceFieldText.leftHome)
        let several = DeviceFieldDisplay.make(selection: [id, motion.id.rawValue], devices: [], homeLoaded: true)
        #expect(several.line?.text == DeviceFieldText.goneCountLine(2))
        let picker = DeviceListing.picker(devices: [], allowsAny: true, homeLoaded: true)
        #expect(picker.empty == .noDevices && picker.empty?.title == DeviceFieldText.noDevices)
        #expect(DeviceListing.picker(devices: []).empty == .loading)
    }
}

/// Holds a log read until the test opens it.
private actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    var isWaiting: Bool {
        !waiters.isEmpty
    }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters = []
    }
}
