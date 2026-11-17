// FastToggleTests — a light switched on and off within a second (owner, 2026-11-16 21:42): every hop below the
// HomeKit delegate keeps both changes, in delivery order, even when they carry the same timestamp.

import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("Fast on/off ordering")
struct FastToggleTests {
    typealias Fix = TriggerFixture
    typealias Char = HAPCharacteristic

    static let lamp = DeviceID(backend: "homekit", accessory: "LAMP", service: "SVC-LIGHT")
    static let onRef = HAPCharacteristicRef(accessory: "LAMP", service: "SVC-LIGHT", characteristic: Char.on)

    @Test("the tracker publishes on then off from two notifications in the same instant, in order")
    func trackerKeepsBoth() {
        var tracker = HomeKitStateTracker()
        tracker.load([HAP.lamp()])
        let t0 = Fix.t0
        _ = tracker.characteristicUpdated(false, for: Self.onRef, at: t0)

        let on = tracker.characteristicUpdated(true, for: Self.onRef, at: t0.addingTimeInterval(1))
        let off = tracker.characteristicUpdated(false, for: Self.onRef, at: t0.addingTimeInterval(1))

        #expect(on == [.stateChanged(
            device: Self.lamp,
            capability: .onOff,
            value: true,
            previous: false,
            at: t0.addingTimeInterval(1)
        )])
        #expect(off == [.stateChanged(
            device: Self.lamp,
            capability: .onOff,
            value: false,
            previous: true,
            at: t0.addingTimeInterval(1)
        )])
        #expect(tracker.lastKnownValue(Self.lamp, .onOff) == false)
        #expect(tracker.value(of: Self.lamp, .onOff) == false)
    }

    @Test("on then off in the same tick: the hub ends off and an equals-false trigger fires once, from on")
    func hubAndTriggerKeepBoth() async throws {
        let harness = try await TriggerHarness.make()
        await harness.change(Fix.lampID, .onOff, false, previous: true)
        _ = await harness.settle()
        try await harness.register([
            "device_id": .string(Fix.lampID.rawValue), "capability": "on_off",
            "condition": "equals", "value": false,
        ], slug: "lamp_off")

        // Back to back, no await on anything but the backend's own synchronous emit: one tick.
        await harness.change(Fix.lampID, .onOff, true, previous: false)
        await harness.change(Fix.lampID, .onOff, false, previous: true)

        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["value"] == false)
        #expect(fires.first?.event["previous_value"] == true)
        #expect(await harness.hub.lastKnownValue(Fix.lampID, .onOff) == false)
        #expect(await harness.hub.device(Fix.lampID)?.state["on_off"] == false)
    }

    @Test("every subscriber of the hub sees on then off, in order")
    func hubStreamKeepsOrder() async throws {
        let harness = try await TriggerHarness.make()
        let stream = await harness.hub.events()
        await harness.change(Fix.lampID, .onOff, false, previous: true)
        await harness.change(Fix.lampID, .onOff, true, previous: false)
        await harness.change(Fix.lampID, .onOff, false, previous: true)

        var values: [JSONValue] = []
        for await event in stream {
            if case let .stateChanged(device, .onOff, value, _, _) = event, device == Fix.lampID {
                values.append(value)
            }
            if values.count == 3 {
                break
            }
        }
        #expect(values == [false, true, false])
    }
}
