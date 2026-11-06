// InspectorIntegrationTests — the seams between the Flow inspector's pieces (D-89 to D-92): choosing a capability
// or a device is one config edit, so one undo step restores the exact previous config; and the "Set to" mark and
// the "Fires when" sentence follow the same "Now" feed as the Capability field's line, so a reading nobody shows
// publishes nothing.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import os
import Testing

@MainActor
@Suite("Inspector — one edit per choice, one live feed")
struct InspectorIntegrationTests {
    private let lamp = DeviceFixtures.lamp
    private let motion = DeviceFixtures.motion
    private let climate = DeviceFixtures.climate

    private func document(_ type: ActionType, _ config: [String: JSONValue]) throws -> (EditorDocument, ActionID) {
        let action = Action(slug: "step", type: type, name: "Step", config: config)
        let document = try UITest.document(Flow(slug: "probe", name: "Probe", actions: [action]))
        return (document, action.id)
    }

    /// What the Capability field's binding does with a choice: one `setConfig` of ``CapabilityChoice``'s edits.
    private func choose(_ capability: String, _ document: EditorDocument, _ id: ActionID) {
        let action = document.action(id: id)
        document.setConfig(id, field: "capability", CapabilityChoice.edits(
            choosing: capability, in: action?.config ?? [:], type: action?.type ?? .deviceEvent
        ))
    }

    /// What the Device field's binding does with a choice.
    private func chooseDevices(_ ids: [String], _ document: EditorDocument, _ id: ActionID, home: [Device]) throws {
        let action = try #require(document.action(id: id))
        let field = try #require(ActionSchemas.fields(for: action.type).first { $0.kind == .device })
        document.setConfig(id, field: field.key, CapabilityChoice.edits(
            choosingDevices: ids, field: field, in: action.config, type: action.type, devices: home
        ))
    }

    // MARK: - One undo step

    @Test("A Device Event's new capability resets a condition that no longer fits, and one undo restores it")
    func capabilityChangeIsOneUndo() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(lamp.id.rawValue), "capability": "brightness", "condition": "greater_than",
            "value": 50,
        ]
        let (document, id) = try document(.deviceEvent, before)
        choose("on_off", document, id)
        #expect(document.action(id: id)?.config == [
            "device_id": .string(lamp.id.rawValue), "capability": "on_off", "condition": "changed",
        ])
        #expect(document.undoStack.undoCount == 1, "the capability and the condition are one edit")
        document.undo()
        #expect(document.action(id: id)?.config == before)
        #expect(!document.canUndo)
    }

    @Test("A kept condition whose value no longer suits loses only the value, in the same undo step")
    func keptConditionClearsUnsuitedValue() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(motion.id.rawValue), "capability": "motion", "condition": "equals", "value": true,
        ]
        let (document, id) = try document(.deviceEvent, before)
        choose("battery", document, id)
        #expect(document.action(id: id)?.config == [
            "device_id": .string(motion.id.rawValue), "capability": "battery", "condition": "equals",
        ])
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.action(id: id)?.config == before)
    }

    @Test("A condition that still fits keeps its value; the one edit stores only the capability")
    func keptConditionIsOneUndo() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(climate.id.rawValue), "capability": "humidity", "condition": "crosses_above",
            "value": 60,
        ]
        let (document, id) = try document(.deviceEvent, before)
        choose("temperature", document, id)
        var expected = before
        expected["capability"] = "temperature"
        #expect(document.action(id: id)?.config == expected)
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.action(id: id)?.config == before)
    }

    @Test("A device that lacks the capability picks one it has, resets the condition, all in one undo step")
    func deviceChangeIsOneUndo() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(lamp.id.rawValue), "capability": "brightness", "condition": "greater_than",
            "value": 50, "debounce_ms": 0,
        ]
        let (document, id) = try document(.deviceEvent, before)
        try chooseDevices([motion.id.rawValue], document, id, home: DeviceFixtures.all)
        #expect(document.action(id: id)?.config == [
            "device_id": .string(motion.id.rawValue), "capability": "motion", "condition": "changed",
            "debounce_ms": 0,
        ])
        #expect(document.undoStack.undoCount == 1, "device, capability and condition are one edit")
        document.undo()
        #expect(document.action(id: id)?.config == before)
    }

    @Test("A device that has the capability, or a Home not loaded yet, changes only the device")
    func deviceChangeKeepsCapability() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(lamp.id.rawValue), "capability": "brightness", "condition": "greater_than",
            "value": 50,
        ]
        let (document, id) = try document(.deviceEvent, before)
        try chooseDevices([AnyDeviceChoice.value], document, id, home: DeviceFixtures.all)
        var expected = before
        expected["device_id"] = .string(AnyDeviceChoice.value)
        #expect(document.action(id: id)?.config == expected, "any device: the union still has Brightness")
        document.endCoalescing()
        try chooseDevices([motion.id.rawValue], document, id, home: [])
        expected["device_id"] = .string(motion.id.rawValue)
        #expect(document.action(id: id)?.config == expected, "nothing loaded: nothing to judge")
    }

    @Test("A Device Action's device change picks a Control the new device has, in one undo step")
    func deviceActionChange() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(lamp.id.rawValue), "capability": "on_off", "value": true,
        ]
        let (document, id) = try document(.deviceAction, before)
        try chooseDevices([DeviceFixtures.lock.id.rawValue], document, id, home: DeviceFixtures.all)
        #expect(document.action(id: id)?.config["capability"] == "lock")
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.action(id: id)?.config == before)
    }

    @Test("A Device Action's new capability drops a Set to it rejects, and one undo restores both")
    func actionCapabilityChangeIsOneUndo() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(lamp.id.rawValue), "capability": "on_off", "value": true,
        ]
        let (document, id) = try document(.deviceAction, before)
        choose("brightness", document, id)
        #expect(document.action(id: id)?.config == ["device_id": .string(lamp.id.rawValue), "capability": "brightness"])
        let issues = try ActionConfigs.issues(for: #require(document.action(id: id)))
        #expect(issues.contains { $0.field == "value" }, "the engine now says Set to is required: \(issues)")
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.action(id: id)?.config == before)
    }

    @Test("Ticking a device that shares nothing keeps the capability; one undo restores the devices")
    func tickWithNothingSharedIsOneUndo() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(lamp.id.rawValue), "capability": "on_off", "value": true,
        ]
        let (document, id) = try document(.deviceAction, before)
        try chooseDevices([lamp.id.rawValue, DeviceFixtures.lock.id.rawValue], document, id, home: DeviceFixtures.all)
        let after = try #require(document.action(id: id)?.config)
        #expect(after["capability"] == "on_off" && after["value"] == true, "\(after)")
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.action(id: id)?.config == before)
    }

    // MARK: - One live feed

    private func loaded() -> InspectorData {
        let data = InspectorData(coalesce: .seconds(60))
        data.replace([lamp, motion])
        return data
    }

    private func reading(_ value: JSONValue, _ capability: Capability, on device: Device) -> DeviceEvent {
        .stateChanged(device: device.id, capability: capability, value: value, previous: nil, at: Date())
    }

    @Test("A reading nothing shows publishes nothing: no device list, no picker feed, no Now snapshot")
    func unshownReadingPublishesNothing() {
        let data = loaded()
        let key = InspectorNowFeed.key(device: lamp, capability: .brightness)
        if let key {
            data.nowFeed.watch(key)
        }
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = data.devices
            _ = data.feed.devices
            _ = data.nowFeed.snapshots
            _ = data.nowFeed.logs
            _ = data.knownNames
        } onChange: {
            changed.withLock { $0 = true }
        }
        data.handle(reading(true, .motion, on: motion))
        data.handle(reading(12, .battery, on: motion))
        data.handle(reading(false, .onOff, on: lamp))
        data.flush()
        let anything = changed.withLock { $0 }
        #expect(!anything, "nothing observable changed")
        #expect(data.nowFeed.reading(.brightness, on: lamp)?.value(of: .brightness) == 60)
    }

    @Test("The Set to mark and the Fires when sentence take the shown reading from the Now feed")
    func setToAndFiresWhenFollowTheNowFeed() throws {
        let data = loaded()
        let devices = data.devices
        #expect(data.nowFeed.reading(.brightness, on: lamp) == lamp, "nothing followed: the device as loaded")
        let key = try #require(InspectorNowFeed.key(device: lamp, capability: .brightness))
        data.nowFeed.watch(key)
        data.handle(reading(15, .brightness, on: lamp))
        data.flush()
        let live = data.nowFeed.reading(.brightness, on: lamp)
        #expect(CapabilityValueModel.liveValue(of: .brightness, on: live) == 15, "the Set to mark")
        let trigger: [String: JSONValue] = [
            "device_id": .string(lamp.id.rawValue), "capability": "brightness", "condition": "greater_than",
            "value": 50,
        ]
        let sentence = try #require(InspectorFieldCoding.conditionSummary(config: trigger, device: live))
        #expect(sentence.hasSuffix("It is below that now."), "says where the reading is now: \(sentence)")
        var turnsOn = trigger
        turnsOn["capability"] = "on_off"
        turnsOn["condition"] = "equals"
        turnsOn["value"] = true
        #expect(
            InspectorFieldCoding.conditionSummary(config: turnsOn, device: live)
                == "Starts the Flow when \(lamp.name) turns on.",
            "a state sentence names the real device (mockup 06 `condition`)"
        )
        #expect(data.devices == devices, "the form's device list was not republished")
        #expect(data.feed.devices.isEmpty, "the picker feed was not touched")
        data.handle(.reachabilityChanged(device: lamp.id, reachable: false, at: Date()))
        data.flush()
        #expect(
            CapabilityValueModel.liveValue(of: .brightness, on: data.nowFeed.reading(.brightness, on: lamp)) == nil,
            "an unreachable device has no value now"
        )
        data.nowFeed.unwatch(key)
        #expect(data.nowFeed.reading(.brightness, on: lamp) == lamp, "unwatched: as loaded")
    }
}
