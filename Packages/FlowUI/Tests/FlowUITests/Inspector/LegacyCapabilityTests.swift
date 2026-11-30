// LegacyCapabilityTests — a stored legacy `custom(<UUID>)` (ADR 0034 §7) reads as the capability it became on the
// step's devices, an edit stores the new slug, and a store-side rewrite reaches the open editor (review finding 2).

import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Legacy capabilities in the inspector and the open editor (ADR 0034 §7)")
@MainActor
struct LegacyCapabilityTests {
    static let active = "custom(\(HAPCharacteristic.active))"
    static let rotation = "custom(\(HAPCharacteristic.rotationSpeed))"
    static let heaterID = DeviceID(backend: "homekit", accessory: "HC", service: "S1")
    static let tvID = DeviceID(backend: "homekit", accessory: "TV", service: "S1")

    static let heater = Device(
        id: heaterID, backend: "homekit", name: "Heat Pump", room: "Den", type: .heaterCooler,
        capabilities: [.onOff, .thermostatMode], reachable: true, lastSeen: nil,
        state: ["on_off": true, "thermostat_mode": "heat"]
    )
    /// A Television still reports Active as `custom` (Active moved only on three types).
    static let television = Device(
        id: tvID, backend: "homekit", name: "TV", room: "Den", type: DeviceType("television"),
        capabilities: [.custom(HAPCharacteristic.active)], reachable: true, lastSeen: nil,
        state: [active: 1]
    )

    static func config(_ device: DeviceID, _ capability: String) -> [String: JSONValue] {
        ["device_id": .string(device.rawValue), "capability": .string(capability), "value": true]
    }

    // MARK: - Reading

    @Test("a heater-cooler's old Active reads as on_off; a Television's, an unloaded Home and mixed devices keep it")
    func resolves() {
        let devices = [Self.heater, Self.television]
        #expect(InspectorFieldCoding.resolvedLegacyCapability(
            in: Self.config(Self.heaterID, Self.active), devices: devices
        ) == "on_off")
        #expect(InspectorFieldCoding.resolvedLegacyCapability(
            in: Self.config(Self.tvID, Self.active), devices: devices
        ) == nil)
        #expect(InspectorFieldCoding.resolvedLegacyCapability(
            in: Self.config(Self.heaterID, Self.active), devices: []
        ) == nil)
        let both: [String: JSONValue] = [
            "device_ids": [.string(Self.heaterID.rawValue), .string(Self.tvID.rawValue)],
            "capability": .string(Self.active),
        ]
        #expect(InspectorFieldCoding.resolvedLegacyCapability(in: both, devices: devices) == nil)
        // "Any device" takes only a characteristic that moved on every type, as the trigger does.
        let anyActive: [String: JSONValue] = ["device_id": "any", "capability": .string(Self.active)]
        let anyRotation: [String: JSONValue] = ["device_id": "any", "capability": .string(Self.rotation)]
        #expect(InspectorFieldCoding.resolvedLegacyCapability(in: anyActive, devices: devices) == nil)
        #expect(InspectorFieldCoding.resolvedLegacyCapability(in: anyRotation, devices: devices) == "fan_speed")
        // A standard capability is never touched.
        #expect(InspectorFieldCoding.resolvedLegacyCapability(
            in: Self.config(Self.heaterID, "on_off"), devices: devices
        ) == nil)
    }

    @Test("the capability list shows the resolved capability, not a struck-through 'not on this device' row")
    func listingHasNoGoneRow() {
        let listing = CapabilityListing.make(scope: .device(Self.heater), mode: .action, selection: Self.active)
        #expect(!listing.sections.contains { $0.kind == .gone })
        #expect(listing.rows.contains { $0.capability == .onOff })
        let tv = CapabilityListing.make(scope: .device(Self.television), mode: .trigger, selection: Self.active)
        #expect(!tv.sections.contains { $0.kind == .gone })
        let lamp = CapabilityListing.make(scope: .device(Self.heater), mode: .trigger, selection: "brightness")
        #expect(lamp.sections.first?.kind == .gone)
    }

    @Test("'Set to' gets the resolved capability's control (On / Off), not the text editor")
    func setToGetsItsControl() {
        let shown = InspectorFieldCoding.resolvingLegacyCapability(
            in: Self.config(Self.heaterID, Self.active), devices: [Self.heater]
        )
        let capability = CapabilityValueModel.capability(in: shown)
        #expect(capability == .onOff)
        guard case .segments = CapabilityValueModel.editor(for: capability, value: true, on: .heaterCooler) else {
            Issue.record("expected segments for on_off")
            return
        }
    }

    // MARK: - Writing

    @Test("an edit to any row of the step stores the resolved capability; one that sets the capability wins")
    func editStoresNewSlug() {
        let stored = Self.config(Self.heaterID, Self.active)
        let edits = InspectorFieldCoding.storingResolvedCapability(
            ["value": .some(false)], in: stored, devices: [Self.heater]
        )
        #expect(edits["capability"] == .some(.string("on_off")))
        #expect(edits["value"] == .some(false))
        let chosen = InspectorFieldCoding.storingResolvedCapability(
            ["capability": .some("thermostat_mode")], in: stored, devices: [Self.heater]
        )
        #expect(chosen["capability"] == .some("thermostat_mode"))
        let tv = InspectorFieldCoding.storingResolvedCapability(
            ["value": .some(false)], in: Self.config(Self.tvID, Self.active), devices: [Self.television]
        )
        #expect(tv["capability"] == nil)
    }

    // MARK: - The open editor

    static func flow() -> Flow {
        Flow(slug: "heat", name: "Heat", actions: [
            Action(slug: "power", type: .deviceEvent, name: "Power", config: [
                "device_id": .string(heaterID.rawValue), "capability": .string(active), "condition": "changed",
            ]),
            Action(slug: "fan", type: .deviceAction, name: "Fan", config: [
                "device_id": .string(heaterID.rawValue), "capability": .string(rotation), "value": 50,
            ], position: Point(x: 0, y: 140)),
        ], edges: [Edge(from: "power", to: "fan")])
    }

    static func capability(_ flow: Flow, _ slug: Slug) -> String? {
        flow.action(slug)?.config["capability"]?.stringValue
    }

    @Test("a rewrite reaches a document with unsaved edits: the slug changes, the edits stay, undo keeps the slug")
    func documentAdoptsRewrite() throws {
        let document = try UITest.document(Self.flow())
        document.setFlowName("Heat renamed")
        document.endCoalescing()
        // The user already chose another capability for the fan step: the store's rewrite must not undo that.
        let fan = try #require(document.flow.action("fan"))
        document.setConfig(fan.id, key: "capability", "fan_mode")
        var stored = Self.flow()
        stored.id = document.flow.id
        stored.actions = stored.actions.enumerated().map { index, action in
            var action = action
            action.id = document.flow.actions[index].id
            action.config["capability"] = .string(index == 0 ? "on_off" : "fan_speed")
            return action
        }
        let undoCount = document.undoStack.undoCount
        document.adoptRewrittenCapabilities(from: stored)
        #expect(Self.capability(document.flow, "power") == "on_off")
        #expect(Self.capability(document.flow, "fan") == "fan_mode")
        #expect(document.flow.name == "Heat renamed")
        #expect(document.undoStack.undoCount == undoCount)
        #expect(document.saveState == .dirty)
        // Undo back to before every edit: the name and fan return, the rewritten slug does not.
        document.undo()
        document.undo()
        #expect(document.flow.name == "Heat")
        #expect(Self.capability(document.flow, "fan") == Self.rotation)
        #expect(Self.capability(document.flow, "power") == "on_off")
    }

    @Test("AppModel reloads a Flow the runtime rewrote and the open editor's next save keeps the new slug")
    func appModelReloadsRewrittenFlow() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        let saved = try await repository.save(Self.flow(), at: UITest.t0)
        let model = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        let document = try #require(model.document)
        #expect(document.flow.id == saved.id)
        document.setFlowName("Heat renamed")
        // What the recorder runs when the heater arrives with its type; then the runtime's event names the Flow.
        let database = try #require(await runtime.database)
        let counts = try await database.rewriteLegacyCapabilities(
            deviceID: Self.heaterID.rawValue, type: "heater_cooler"
        )
        #expect(counts.actions == 2)
        await model.reloadChanged([saved.id])
        #expect(Self.capability(document.flow, "power") == "on_off")
        #expect(Self.capability(document.flow, "fan") == "fan_speed")
        #expect(document.flow.name == "Heat renamed")
        await document.save()
        let after = try #require(try await repository.flow(id: saved.id))
        #expect(Self.capability(after, "power") == "on_off")
        #expect(Self.capability(after, "fan") == "fan_speed")
        #expect(after.name == "Heat renamed")
        #expect(Self.capability(model.flows.first { $0.id == saved.id } ?? after, "power") == "on_off")
        await model.stop()
        await runtime.stop()
    }

    @Test("AppModel reloadChanged adds a Flow the list does not have yet (an MCP save)")
    func reloadChangedAddsUnknownFlow() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let model = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        #expect(model.flows.isEmpty)
        let repository = try #require(await runtime.flowRepository)
        let saved = try await repository.save(Self.flow(), at: UITest.t0)
        await model.reloadChanged([saved.id])
        #expect(model.flows.map(\.id) == [saved.id])
        await model.stop()
        await runtime.stop()
    }
}
