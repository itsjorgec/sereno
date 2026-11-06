// DeviceActionGetTests — the FlowUI side of Device Action "Get state" and Store "For each" (ADR 0033 §5, D-95):
// the Mode row and the rows per mode, the mode switch as one edit and one undo step, "Any device" and every
// capability in Get state, the failure line under the form, `item` in a Store's Row only, and the autocomplete
// after a Get state step.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

@MainActor
@Suite("Inspector — Device Action Get state and Store For each (ADR 0033)")
struct DeviceActionGetTests {
    private static let lamp = Device(
        id: DeviceID(backend: "homekit", accessory: "L", service: "1"), backend: "homekit", name: "Lamp",
        room: "Living Room", type: .light, capabilities: [.onOff, .brightness], reachable: true, lastSeen: nil,
        state: ["on_off": true, "brightness": 60]
    )
    private static let sensor = Device(
        id: DeviceID(backend: "homekit", accessory: "S", service: "1"), backend: "homekit", name: "Den Sensor",
        room: "Den", type: .sensor, capabilities: [.humidity, .temperature, .battery], reachable: true,
        lastSeen: nil, state: ["humidity": 48, "temperature": 21, "battery": 90]
    )
    private static let home = [lamp, sensor]

    private func visibleKeys(_ config: [String: JSONValue]) -> [String] {
        ActionSchemas.visibleFields(for: .deviceAction, config: config).map(\.key)
    }

    private func visible(_ kind: FieldKind, _ config: [String: JSONValue]) throws -> FieldSchema {
        try #require(ActionSchemas.visibleFields(for: .deviceAction, config: config).first { $0.kind == kind })
    }

    private func applied(_ edits: [String: JSONValue?], to config: [String: JSONValue]) -> [String: JSONValue] {
        var next = config
        InspectorFieldCoding.apply(edits, to: &next)
        return next
    }

    // MARK: - Rows per mode

    @Test("Mode is the first row; Set state keeps today's rows, Get state drops Set to, Transition and Verify")
    func rowsPerMode() throws {
        #expect(visibleKeys([:]) == ["mode", "device_id", "capability", "value", "transition_ms", "verify"])
        #expect(visibleKeys(["mode": "set"]) == visibleKeys([:]))
        #expect(visibleKeys(["mode": "get"]) == ["mode", "device_id", "capability"])
        let mode = try #require(ActionSchemas.visibleFields(for: .deviceAction, config: [:]).first)
        #expect(mode.key == "mode" && mode.label == "Mode" && mode.coding == .deviceActionMode)
        #expect(mode.kind.options.map(\.title) == ["Set state", "Get state"])
        #expect(mode.defaultValue == "set")
        #expect(InspectorFieldCoding.text(mode, in: [:]) == "set", "absent reads as Set state")
    }

    @Test("Get state offers Any device and every capability; Set state neither (the trigger keeps Any device)")
    func pickerPerMode() throws {
        let setDevice = try visible(.device, [:])
        let getDevice = try visible(.device, ["mode": "get"])
        #expect(setDevice.allowsMultiple && !setDevice.allowsAnyDevice)
        #expect(getDevice.allowsMultiple && getDevice.allowsAnyDevice)
        #expect(ActionSchemas.visibleFields(for: .deviceEvent, config: [:]).first { $0.kind == .device }?
            .allowsAnyDevice == true)
        #expect(try visible(.capability, [:]).writableOnly)
        #expect(try !visible(.capability, ["mode": "get"]).writableOnly)
        #expect(CapabilityChoice.writableOnly(type: .deviceAction, config: [:]))
        #expect(!CapabilityChoice.writableOnly(type: .deviceAction, config: ["mode": "get"]))
        let sensorID = Self.sensor.id.rawValue
        let readable = try AnyDeviceChoice.capabilityOptions(
            selection: [sensorID], devices: Self.home, writableOnly: visible(.capability, ["mode": "get"])
                .writableOnly
        )
        #expect(readable.contains(.humidity) && readable.contains(.temperature))
        let settable = try AnyDeviceChoice.capabilityOptions(
            selection: [sensorID], devices: Self.home, writableOnly: visible(.capability, [:]).writableOnly
        )
        #expect(settable.isEmpty)
        let any = AnyDeviceChoice.capabilityOptions(selection: ["any"], devices: Self.home, writableOnly: false)
        #expect(Set(any) == [.onOff, .brightness, .humidity, .temperature, .battery])
    }

    @Test("Any device stands alone beside several devices: choosing it replaces the list, a device replaces it")
    func anyBesideSeveral() {
        let lamp = Self.lamp.id.rawValue
        let sensor = Self.sensor.id.rawValue
        let any = UnmappedRef.choosing("any", in: [lamp, sensor], allowsMultiple: true)
        #expect(any.selection == ["any"] && any.dismiss)
        let device = UnmappedRef.choosing(lamp, in: ["any"], allowsMultiple: true)
        #expect(device.selection == [lamp] && !device.dismiss)
        #expect(UnmappedRef.choosing(sensor, in: [lamp], allowsMultiple: true).selection == [lamp, sensor])
        let field = ActionSchemas.visibleFields(for: .deviceAction, config: ["mode": "get"])
            .first { $0.kind == .device }
        #expect(field.map { InspectorFieldCoding.edits(forDevices: ["any"], field: $0) } == [
            "device_id": .string("any"), "device_ids": InspectorFieldCoding.removal,
        ])
    }

    @Test("a device pick in Get state keeps a capability that only reads, and picks one the devices report")
    func devicePickInGet() throws {
        let field = try visible(.device, ["mode": "get"])
        let config: [String: JSONValue] = ["mode": "get", "capability": "humidity"]
        let kept = CapabilityChoice.edits(
            choosingDevices: [Self.sensor.id.rawValue], field: field, in: config, type: .deviceAction,
            devices: Self.home
        )
        #expect(kept["capability"] == nil, "humidity reads in Get state: \(kept)")
        let any = CapabilityChoice.edits(
            choosingDevices: ["any"], field: field, in: config, type: .deviceAction, devices: Self.home
        )
        #expect(any["capability"] == nil && any["device_id"] == .some(.string("any")))
        let lamp = CapabilityChoice.edits(
            choosingDevices: [Self.lamp.id.rawValue], field: field, in: config, type: .deviceAction,
            devices: Self.home
        )
        #expect(lamp["capability"] == .some(.string("on_off")))
    }

    // MARK: - Switching mode

    @Test("to Get state removes value, verify and transition_ms, templates included; nothing else changes")
    func toGet() {
        let config: [String: JSONValue] = [
            "device_id": .string(Self.lamp.id.rawValue), "capability": "brightness",
            "value": "{{ trigger.value }}", "verify": false, "transition_ms": 300, "timeout_seconds": 10,
            "on_error": "continue",
        ]
        let edits = CapabilityChoice.edits(choosingMode: "get", in: config, devices: Self.home)
        #expect(applied(edits, to: config) == [
            "mode": "get", "device_id": .string(Self.lamp.id.rawValue), "capability": "brightness",
            "timeout_seconds": 10, "on_error": "continue",
        ])
    }

    @Test("to Set state removes mode (absent is Set state), clears Any device and a capability that cannot be set")
    func toSet() {
        let any: [String: JSONValue] = ["mode": "get", "device_id": "any", "capability": "humidity", "retry": 2]
        #expect(applied(CapabilityChoice.edits(choosingMode: "set", in: any, devices: Self.home), to: any)
            == ["retry": 2])
        let sensor: [String: JSONValue] = [
            "mode": "get", "device_id": .string(Self.sensor.id.rawValue), "capability": "humidity",
        ]
        #expect(
            applied(CapabilityChoice.edits(choosingMode: "set", in: sensor, devices: Self.home), to: sensor)
                == ["device_id": .string(Self.sensor.id.rawValue)],
            "nothing on the sensor can be set"
        )
        let lamp: [String: JSONValue] = [
            "mode": "get", "device_ids": [.string(Self.lamp.id.rawValue)], "capability": "battery",
        ]
        #expect(
            applied(CapabilityChoice.edits(choosingMode: "set", in: lamp, devices: Self.home), to: lamp)
                == ["device_ids": [.string(Self.lamp.id.rawValue)], "capability": "on_off"],
            "first Control listed"
        )
        let writable: [String: JSONValue] = [
            "mode": "get", "device_id": .string(Self.lamp.id.rawValue), "capability": "brightness",
        ]
        #expect(applied(CapabilityChoice.edits(choosingMode: "set", in: writable, devices: []), to: writable)
            == ["device_id": .string(Self.lamp.id.rawValue), "capability": "brightness"])
    }

    @Test("the mode in force writes nothing, so a config without mode stays byte-identical")
    func sameModeWritesNothing() {
        let config: [String: JSONValue] = ["device_id": "homekit:L:1", "capability": "on_off", "value": true]
        #expect(CapabilityChoice.edits(choosingMode: "set", in: config, devices: Self.home).isEmpty)
        #expect(CapabilityChoice.edits(choosingMode: "get", in: ["mode": "get"], devices: Self.home).isEmpty)
        #expect(CapabilityChoice.edits(choosingMode: "set", in: ["mode": "set"], devices: Self.home).isEmpty)
    }

    @Test("switching mode is one undo step each way; there and back is byte-identical to never switching")
    func undoSteps() throws {
        let before: [String: JSONValue] = [
            "device_id": .string(Self.lamp.id.rawValue), "capability": "on_off",
        ]
        let action = Action(slug: "step", type: .deviceAction, name: "Step", config: before)
        let document = try UITest.document(Flow(slug: "probe", name: "Probe", actions: [action]))
        func choose(_ mode: String) {
            let config = document.action(id: action.id)?.config ?? [:]
            document.setConfig(
                action.id, field: "mode", CapabilityChoice.edits(choosingMode: mode, in: config, devices: Self.home)
            )
            document.endCoalescing()
        }
        choose("get")
        #expect(document.action(id: action.id)?.config["mode"] == "get")
        #expect(document.undoStack.undoCount == 1)
        choose("set")
        #expect(document.action(id: action.id)?.config == before)
        #expect(document.undoStack.undoCount == 2)
        document.undo()
        #expect(document.action(id: action.id)?.config["mode"] == "get")
        document.undo()
        #expect(document.action(id: action.id)?.config == before)
        #expect(!document.canUndo)
    }

    // MARK: - The line under the form

    @Test("Get state says what a device that does not answer does, by the form of the config")
    func failureNote() {
        func note(_ config: [String: JSONValue]) -> String? {
            ActionSchemas.formNote(for: Action(slug: "a", type: .deviceAction, name: "A", config: config))
        }
        let single = "If the device does not answer within 5 seconds, this step fails."
        let list = "A device that does not answer within 5 seconds gets an empty value and an error; "
            + "the step still succeeds."
        #expect(note(["device_id": "homekit:S:1"]) == nil, "Set state has no line")
        #expect(note(["mode": "get", "device_id": "homekit:S:1"]) == single)
        #expect(note(["mode": "get"]) == single)
        #expect(note(["mode": "get", "device_ids": ["homekit:S:1", "homekit:T:1"]]) == list)
        #expect(note(["mode": "get", "device_ids": ["homekit:S:1"]]) == list, "one entry in the list form")
        #expect(note(["mode": "get", "device_id": "any"]) == list)
        #expect(ActionSchemas.formNote(for: Action(slug: "s", type: .store, name: "S", config: ["mode": "get"]))
            == nil)
    }

    // MARK: - Store "For each"

    @Test("For each sits above Row, is optional, and clearing it removes the key")
    func storeEach() throws {
        let each = try #require(ActionSchemas.fields(for: .store).first { $0.key == "each" })
        #expect(each.label == "For each" && each.kind == .template && !each.isRequired)
        #expect(each.placeholder == "{{ get_humidity.readings }}")
        #expect(each.help == "Writes one row per item of this list. Inside the row, {{ item }} is the current one.")
        #expect(ActionSchemas.fields(for: .store).map(\.key).prefix(3) == ["table", "each", "row"])
        #expect(InspectorFieldCoding.edits(forText: "", field: each) == ["each": InspectorFieldCoding.removal])
        #expect(InspectorFieldCoding.edits(forText: "{{ a.readings }}", field: each)
            == ["each": .string("{{ a.readings }}")])
    }

    private static let sampler = Flow(
        slug: "sampler", name: "Sampler",
        actions: [
            Action(slug: "every", type: .schedule, name: "Every", config: ["mode": "interval", "expression": "30m"]),
            Action(
                slug: "get_humidity", type: .deviceAction, name: "Get humidity",
                config: ["mode": "get", "device_id": "any", "capability": "humidity"]
            ),
            Action(
                slug: "get_one", type: .deviceAction, name: "Get one",
                config: ["mode": "get", "device_id": "homekit:S:1", "capability": "humidity"]
            ),
            Action(slug: "save", type: .store, name: "Save", config: [
                "table": "humidity", "each": "{{ get_humidity.readings }}", "row": ["v": "{{ item.value }}"],
            ]),
        ],
        edges: [
            Edge(from: "every", to: "get_humidity"), Edge(from: "get_humidity", to: "get_one"),
            Edge(from: "get_one", to: "save"),
        ]
    )

    private func storeContext(samples: [String: JSONValue] = [:]) -> TemplateContext {
        TemplateContext.make(flow: Self.sampler, action: "save", samples: samples, credentialNames: [])
    }

    @Test("item is offered first in the Row, shaped like one reading, and nowhere else")
    func itemOnlyInRow() throws {
        let config = try #require(Self.sampler.action("save")).config
        let context = storeContext()
        let row = context.forField("row", type: .store, config: config)
        #expect(row.rootOrder.first == "item")
        #expect(row.scope.builtins.contains("item"))
        #expect(row.actionNames["item"] == TemplateContext.itemDetail)
        let value = try row.resolve(#require(TemplatePath.parse("item.device.name")))
        #expect(value.value == "string" && value.isDeclared)
        #expect(row.declaredShapes["item"] == DeviceActionConfig.readingShape)
        for key in ["each", "table"] {
            #expect(!context.forField(key, type: .store, config: config).rootOrder.contains("item"))
        }
        #expect(!context.rootOrder.contains("item"))
        #expect(!context.forField("row", type: .transform, config: config).rootOrder.contains("item"))
        var cleared = config
        cleared.removeValue(forKey: "each")
        #expect(!context.forField("row", type: .store, config: cleared).rootOrder.contains("item"))
        cleared["each"] = "  "
        #expect(!context.forField("row", type: .store, config: cleared).rootOrder.contains("item"))
    }

    @Test("the Row offers item exactly when validation binds it (StoreConfig.hasEach): text without {{ }} does not")
    func itemFollowsValidationRule() throws {
        let config = try #require(Self.sampler.action("save")).config
        let context = storeContext()
        let values: [JSONValue?] = [
            nil, "", "  ", "get_humidity.readings", "{{", "}} {{", 3, ["{{ x }}"], "{{ get_humidity.readings }}",
            "rows: {{ get_humidity.readings }}", "{{ nope( }}",
        ]
        for value in values {
            var edited = config
            edited["each"] = value
            let offered = context.forField("row", type: .store, config: edited).rootOrder.contains("item")
            #expect(offered == StoreConfig.hasEach(edited), "each = \(String(describing: value))")
            #expect(!context.forField("key_fields", type: .store, config: edited).rootOrder.contains("item"))
        }
        var plain = config
        plain["each"] = "get_humidity.readings"
        #expect(
            !context.forField("row", type: .store, config: plain).rootOrder.contains("item"),
            "the case that used to differ: validation does not bind item for text without {{ }}"
        )
    }

    @Test("item is untyped when the list is not known, and sampled from the first element when a run has one")
    func itemShapes() throws {
        let context = storeContext()
        let unknown = context.addingItem(for: "{{ get_humidity.readings | first }}")
        #expect(unknown.declaredShapes["item"] == .string(TemplateContext.anyLeaf))
        #expect(context.addingItem(for: "{{ flow.name }}").declaredShapes["item"] == .string(TemplateContext.anyLeaf))
        let reading: JSONValue = ["value": 51, "device": ["name": "Den Sensor"]]
        let sampled = storeContext(samples: ["get_humidity": ["readings": [reading], "count": 1]])
            .addingItem(for: "{{ get_humidity.readings }}")
        #expect(sampled.samples["item"] == reading)
        let found = try sampled.resolve(#require(TemplatePath.parse("item.value")))
        #expect(found.value == 51 && !found.isDeclared)
        #expect(TemplateContext.singlePath("{{ a.b[0][\"c d\"] }}")?.text == "a.b[0][\"c d\"]")
        #expect(TemplateContext.singlePath("x {{ a }}") == nil)
    }

    @Test("the autocomplete in the Row offers item first; in For each it does not")
    func autocompleteItem() throws {
        let config = try #require(Self.sampler.action("save")).config
        let row = AutocompleteModel(context: storeContext().forField("row", type: .store, config: config))
        row.update(text: "{{ ", caret: 3)
        #expect(row.items.first?.label == "item")
        row.update(text: "{{ item.", caret: 8)
        #expect(Set(row.items.map(\.label)).isSuperset(of: ["device", "value", "error", "observed_at"]))
        let each = AutocompleteModel(context: storeContext().forField("each", type: .store, config: config))
        each.update(text: "{{ ", caret: 3)
        #expect(!each.items.map(\.label).contains("item"))
    }

    // MARK: - Autocomplete after a Get state step

    @Test("downstream of a Get state step: readings[] and failed_count, or the one reading; never confirmed_value")
    func downstreamShapes() {
        let context = storeContext()
        #expect(context.declaredShapes["get_humidity"] == DeviceActionConfig.readingsShape)
        #expect(context.declaredShapes["get_one"] == DeviceActionConfig.readingShape)
        let model = AutocompleteModel(context: context)
        model.update(text: "{{ get_humidity.", caret: 16)
        let list = Set(model.items.map(\.label))
        #expect(list.isSuperset(of: ["readings", "count", "failed_count"]) && !list.contains("confirmed_value"))
        model.update(text: "{{ get_humidity.readings[0].", caret: 28)
        #expect(Set(model.items.map(\.label)).isSuperset(of: ["value", "error", "device"]))
        model.update(text: "{{ get_one.", caret: 11)
        let one = Set(model.items.map(\.label))
        #expect(one.isSuperset(of: ["value", "error", "value_text"]) && !one.contains("confirmed_value"))
        let set = TemplateContext.make(
            flow: Flow(slug: "f", name: "F", actions: [
                Action(slug: "lamp", type: .deviceAction, name: "Lamp", config: ["device_id": "x"]),
                Action(slug: "after", type: .notify, name: "After"),
            ], edges: [Edge(from: "lamp", to: "after")]),
            action: "after", samples: [:], credentialNames: []
        )
        #expect(set.declaredShapes["lamp"] == DeviceActionConfig.declaredOutputShape, "Set state unchanged")
    }
}
