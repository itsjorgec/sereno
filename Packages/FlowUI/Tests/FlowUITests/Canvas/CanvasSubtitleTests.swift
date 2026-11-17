// CanvasSubtitleTests — node subtitles per type (DESIGN §3; `mockups/shared/sample-flow.js` `summary`) and
// the footer line (D-06, DESIGN §9).

import CoreGraphics
import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas subtitles and footers")
struct CanvasSubtitleTests {
    private func summary(
        _ type: ActionType, _ config: [String: JSONValue], _ devices: CanvasDeviceNames = .notLoaded
    ) -> String {
        CanvasSubtitles.summary(for: Action(slug: "a", type: type, name: "A", config: config), devices: devices)
    }

    @Test("Device Event before the device list arrives: the capability part only, never the identifier")
    func deviceEventNotLoaded() {
        #expect(summary(.deviceEvent, ["device_id": .string(DeviceTexts.climateID), "capability": "motion"])
            == "Motion")
        #expect(summary(.deviceEvent, [
            "device_id": .string(DeviceTexts.climateID),
            "capability": "humidity",
            "condition": "crosses_above",
            "value": 60,
        ]) == "Humidity rises above 60%")
        #expect(summary(.deviceEvent, ["device_ids": ["a", "b", "c"], "capability": "on_off"])
            == "3 devices · On / off")
        #expect(summary(.deviceEvent, [:]) == "Choose a device")
    }

    @Test("Device Event: name · capability in the trigger's words (D-93)")
    func deviceEvent() {
        let names = DeviceTexts.names
        let climate = DeviceTexts.climateID
        // 240 pt of 11 pt text in a 218 pt line: the name gives way, the condition and value stay whole (D-93).
        let humid = summary(.deviceEvent, [
            "device_id": .string(climate), "capability": "humidity", "condition": "crosses_above", "value": 60,
        ], names)
        #expect(humid == "Bathr\u{2026}imate · Humidity rises above 60%")
        #expect(summary(.deviceEvent, [
            "device_id": .string(DeviceTexts.motionID), "capability": "humidity", "condition": "between",
            "value": [40, 60],
        ], names) == "E\u{2026}n · Humidity is between 40% and 60%")
        #expect(summary(.deviceEvent, [
            "device_id": .string(DeviceTexts.motionID), "capability": "temperature", "condition": "less_than",
            "value": 18,
        ], names) == "Entry\u{2026}otion · Temperature is below 18 °C")
        #expect(summary(.deviceEvent, ["device_id": .string(DeviceTexts.motionID), "capability": "motion"], names)
            == "Entry Motion · Motion")
        #expect(summary(.deviceEvent, [
            "device_id": .string(DeviceTexts.motionID), "capability": "motion", "condition": "equals", "value": true,
        ], names) == "Entry Motion · Motion")
        #expect(summary(.deviceEvent, [
            "device_id": .string(DeviceTexts.lockID), "capability": "lock", "condition": "equals",
            "value": "unsecured",
        ], names) == "Back\u{2026}Lock) · Lock becomes Unsecured")
        #expect(summary(.deviceEvent, [
            "device_id": .string(DeviceTexts.contactID), "capability": "contact", "condition": "changed",
        ], names) == "Back Door (Door) · Contact")
    }

    @Test("Device Event with held_for: the condition gains \"for 10 min\" (D-136)")
    func deviceEventHeldFor() {
        #expect(summary(.deviceEvent, [
            "device_id": "any", "capability": "on_off", "condition": "equals", "value": false, "held_for": "10m",
        ]) == "Any device · On / off becomes Off for 10 min")
        #expect(summary(.deviceEvent, [
            "device_id": "any", "capability": "humidity", "condition": "greater_than", "value": 70,
            "held_for": 5400,
        ]) == "Any device · Humidity is above 70% for 1 h 30 min")
        #expect(summary(.deviceEvent, [
            "device_id": "any", "capability": "humidity", "condition": "greater_than", "value": 70, "held_for": "soon",
        ]) == "Any device · Humidity is above 70%")
        #expect(summary(.deviceEvent, [
            "device_id": "any", "capability": "humidity", "held_for": "5m",
        ]) == "Any device · Humidity")
        #expect(CanvasSubtitles.heldForWords("45s") == "for 45 s")
        #expect(CanvasSubtitles.heldForWords(3600) == "for 1 h")
        #expect(CanvasSubtitles.heldForWords(.null) == nil)
        #expect(CanvasSubtitles.heldForWords(nil) == nil)
    }

    @Test("Device Event on \"any\": Any device · the capability by name (ADR 0032 §2)")
    func deviceEventAnyDevice() {
        #expect(summary(.deviceEvent, ["device_id": "any", "capability": "humidity"]) == "Any device · Humidity")
        #expect(summary(.deviceEvent, ["device_id": "any", "capability": "leak", "condition": "changed"])
            == "Any device · Leak")
        #expect(summary(.deviceEvent, [
            "device_id": "any", "capability": "humidity", "condition": "greater_than", "value": 70,
        ]) == "Any device · Humidity is above 70%")
        #expect(summary(.deviceEvent, ["device_id": "any"]) == "Any device")
        #expect(summary(.deviceEvent, ["device_id": "any", "capability": "custom(sentinel)"])
            == "Any device · " + DeviceLabels.name(of: .custom("sentinel")))
    }

    @Test("No usable device: Choose a device (open import), Missing device (left the Home), never the id")
    func unusableDevice() {
        let names = DeviceTexts.names
        let gone = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000099:00000043-0000-1000-8000-0026BB765291"
        let action: [String: JSONValue] = ["device_id": .string(gone), "capability": "on_off", "value": false]
        #expect(summary(.deviceAction, action, names) == "Missing device · On / off → Off")
        #expect(summary(.deviceAction, action) == "On / off → Off")
        #expect(summary(
            .deviceAction,
            ["device_id": "$device.porch_lamp", "capability": "on_off", "value": true],
            names
        )
            == "Choose a device · On / off → On")
        #expect(summary(.deviceAction, ["device_id": "$device.porch_lamp", "capability": "on_off", "value": true])
            == "Choose a device · On / off → On")
        #expect(summary(.deviceAction, [:], names) == "Choose a device")
        for text in [summary(.deviceAction, action, names), summary(.deviceAction, action)] {
            #expect(!text.contains("homekit:"))
        }
    }

    @Test("Schedule: solar with signed offset, else mode · expression")
    func schedule() {
        #expect(summary(.schedule, ["mode": "sunset", "offset_minutes": -15]) == "sunset -15m")
        #expect(summary(.schedule, ["mode": "sunrise", "offset_minutes": 10]) == "sunrise +10m")
        #expect(summary(.schedule, ["mode": "sunrise"]) == "sunrise")
        #expect(summary(.schedule, ["mode": "cron", "expression": "0 */1 * * *"]) == "cron · 0 */1 * * *")
        #expect(summary(.schedule, ["expression": "07:30"]) == "daily_at · 07:30")
    }

    @Test("Webhook: methods joined with / and the local path")
    func webhook() {
        #expect(summary(.webhook, ["path": "doorbell"]) == "POST /hooks/doorbell")
        #expect(summary(.webhook, ["path": "x", "methods": ["GET", "PUT"]]) == "GET/PUT /hooks/x")
    }

    @Test("HTTP Request: method and host/path; templates stay raw")
    func httpRequest() {
        #expect(summary(.httpRequest, ["method": "POST", "url": "https://api.example.com/v1/items?x=1"])
            == "POST api.example.com/v1/items")
        #expect(summary(.httpRequest, ["url": "https://example.com/"]) == "GET example.com")
        #expect(summary(.httpRequest, ["method": "GET", "url": "{{ build.url }}"]) == "GET {{ build.url }}")
        #expect(summary(.httpRequest, [:]) == "GET")
    }

    @Test("Device Action: name · capability → formatted value (D-93)")
    func deviceAction() {
        let names = DeviceTexts.names
        let lights = DeviceTexts.lightsID
        #expect(summary(.deviceAction, ["device_id": .string(lights), "capability": "brightness", "value": 40], names)
            == "Dining Lights · Brightness → 40%")
        #expect(summary(.deviceAction, ["device_id": .string(lights), "capability": "on_off", "value": true], names)
            == "Dining Lights · On / off → On")
        #expect(summary(
            .deviceAction,
            ["device_id": .string(DeviceTexts.lockID), "capability": "lock", "value": "secured"],
            names
        ) == "Back Door (Lock) · Lock → Secured")
        #expect(summary(.deviceAction, [
            "device_ids": [.string(lights), .string(DeviceTexts.lockID), "x"], "capability": "on_off", "value": false,
        ], names) == "3 devices · On / off → Off")
        #expect(summary(.deviceAction, [
            "device_id": .string(DeviceTexts.motionID), "capability": "color_temperature", "value": 2700,
        ], names) == "Entry\u{2026}tion · \(DeviceLabels.name(of: .colorTemperature)) → 2700 K")
    }

    @Test("Device Action: a template value is shown as written, not evaluated")
    func deviceActionTemplate() {
        #expect(summary(.deviceAction, [
            "device_id": .string(DeviceTexts.lightsID), "capability": "brightness",
            "value": "{{ trigger.value / 2 | round }}",
        ], DeviceTexts.names) == "Dining Lights · Brightness → {{ trigger.value / 2 | round }}")
    }

    @Test("A long device name shortens in the middle; the capability and value stay whole")
    func longName() {
        let id = "homekit:A:B"
        let names = CanvasDeviceNames(devices: [
            DeviceTexts.device(id, "Downstairs Guest Bathroom Ceiling Lights", room: "Guest", type: .light),
        ])
        let text = summary(.deviceAction, ["device_id": .string(id), "capability": "brightness", "value": 40], names)
        #expect(text.hasSuffix(" · Brightness → 40%"))
        #expect(text.hasPrefix("Downst"))
        #expect(text.contains("\u{2026}"))
        #expect(CanvasTextMeasure.subtitle.fits(text))
    }

    @Test("Device Action in Get state: Get · capability · device (ADR 0033 §5); Set state unchanged")
    func deviceActionGet() {
        let names = DeviceTexts.names
        let climate = DeviceTexts.climateID
        #expect(summary(.deviceAction, ["mode": "get", "device_id": .string(climate), "capability": "humidity"], names)
            == "Get · Humidity · Bathroom Climate")
        #expect(summary(.deviceAction, [
            "mode": "get", "device_ids": [.string(climate), .string(DeviceTexts.motionID), "x"],
            "capability": "humidity",
        ], names) == "Get · Humidity · 3 devices")
        #expect(summary(.deviceAction, ["mode": "get", "device_id": "any", "capability": "humidity"])
            == "Get · Humidity · Any device")
        #expect(summary(.deviceAction, ["mode": "get", "device_id": "any"]) == "Get · Any device")
        #expect(
            summary(.deviceAction, ["mode": "get", "device_id": .string(climate), "capability": "humidity"])
                == "Get · Humidity",
            "before the device list arrives: never the identifier"
        )
        #expect(summary(.deviceAction, ["mode": "set", "device_id": "any", "capability": "on_off", "value": true])
            == "Any device · On / off → On")
    }

    @Test("Get state with no usable device leads with the warning, drawn in warning; VoiceOver reads it in words")
    func deviceActionGetWarnings() {
        let names = DeviceTexts.names
        let gone = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000099:00000043-0000-1000-8000-0026BB765291"
        func line(_ config: [String: JSONValue]) -> CanvasSubtitle {
            CanvasSubtitles.subtitle(
                for: Action(slug: "a", type: .deviceAction, name: "A", config: config), devices: names
            )
        }
        let missing = line(["mode": "get", "device_id": .string(gone), "capability": "humidity"])
        #expect(missing.text == "Missing device · Get · Humidity")
        #expect(missing.warning == .missingDevice && missing.warningLength == "Missing device".utf16.count)
        #expect(missing.spokenText == "Device is no longer in this Home · Get · Humidity")
        let open = line(["mode": "get", "device_id": "$device.den", "capability": "humidity"])
        #expect(open.text == "Choose a device · Get · Humidity" && open.warning == .needsDevice)
        #expect(line(["mode": "get"]).text == "Choose a device · Get")
    }

    @Test("Get state: a long device name at the end shortens in the middle; the full line is the tooltip")
    func deviceActionGetShortens() {
        let id = "homekit:A:B"
        let names = CanvasDeviceNames(devices: [
            DeviceTexts.device(id, "Downstairs Guest Bathroom Ceiling Humidity Sensor", room: "Guest", type: .sensor),
        ])
        let line = CanvasSubtitles.subtitle(
            for: Action(slug: "a", type: .deviceAction, name: "A", config: [
                "mode": "get", "device_id": .string(id), "capability": "humidity",
            ]),
            devices: names
        )
        #expect(line.text.hasPrefix("Get · Humidity · Downst"))
        #expect(line.text.contains("\u{2026}") && line.text.hasSuffix("Sensor"))
        #expect(CanvasTextMeasure.subtitle.fits(line.text))
        #expect(line.fullText == "Get · Humidity · Downstairs Guest Bathroom Ceiling Humidity Sensor")
        #expect(line.toolTip == line.fullText && line.spokenText == line.fullText)
    }

    @Test("Condition, Transform, Delay, Store, Notify, Send to Flow")
    func logicAndData() {
        #expect(summary(.condition, ["rules": [[:]], "match": "any"]) == "1 rule · any")
        #expect(summary(.condition, [:]) == "0 rules · all")
        #expect(summary(.transform, ["mode": "build", "template": ["a": 1, "b": 2]]) == "build · 2 fields")
        #expect(summary(.transform, ["mode": "extract", "template": "{{ x }}"]) == "extract")
        #expect(summary(.delay, ["duration": "10m"]) == "10m")
        #expect(summary(.delay, ["duration": 30]) == "30s")
        #expect(summary(.delay, ["until": "{{ event.at }}", "duration": "5m"]) == "until {{ event.at }}")
        #expect(summary(.store, ["mode": "upsert", "table": "readings"]) == "upsert → readings")
        #expect(summary(.store, [:]) == "insert")
        #expect(summary(.notify, ["title": "Someone's home"]) == "macos · “Someone's home”")
        #expect(summary(.sendToFlow, ["target_flow": "lights_off", "mode": "fire_and_forget"])
            == "lights_off · fire & forget")
        #expect(summary(.sendToFlow, [:]) == "No Flow · wait")
    }

    @Test("An empty summary falls back to the type label")
    func fallback() {
        #expect(summary(.delay, [:]) == "Delay")
    }

    @Test("Footer: error first, then the note, then Flow return (D-06); nil when empty")
    func footer() {
        #expect(CanvasSubtitles.footer(notes: "", isReturn: false) == nil)
        #expect(CanvasSubtitles.footer(notes: "  ", isReturn: true) == "Flow return")
        #expect(CanvasSubtitles.footer(notes: "Line one\nline two", isReturn: false) == "Line one line two")
        #expect(CanvasSubtitles.footer(notes: "n", isReturn: true, errorMessage: "timed out")
            == "timed out · n · Flow return")
    }

    @Test("The scene uses the summaries and the footer rules")
    func scene() {
        let flow = Flow(
            slug: "f", name: "F",
            actions: [
                Action(slug: "a", type: .delay, name: "A", config: ["duration": "5m"], notes: "wait"),
                Action(slug: "b", type: .notify, name: "B", position: Point(x: 0, y: 200)),
            ],
            edges: [Edge(from: "a", to: "b")],
            returnAction: "b"
        )
        let scene = CanvasScene(flow: flow)
        #expect(scene.node("a")?.subtitle == "5m")
        #expect(scene.node("a")?.footer == "wait")
        #expect(scene.node("b")?.footer == "Flow return")
        #expect(scene.node("b")?.isReturn == true)
    }

    @Test("The scene names devices once the list arrives and follows a rename")
    func sceneDeviceNames() {
        let flow = Flow(slug: "f", name: "F", actions: [
            Action(slug: "dim", type: .deviceAction, name: "Dim", config: [
                "device_id": .string(DeviceTexts.lightsID), "capability": "brightness", "value": 40,
            ]),
        ])
        #expect(CanvasScene(flow: flow).node("dim")?.subtitle == "Brightness → 40%")
        #expect(CanvasScene(flow: flow, devices: DeviceTexts.names).node("dim")?.subtitle
            == "Dining Lights · Brightness → 40%")
        var renamed = DeviceTexts.all
        renamed[0].name = "Table Lights"
        #expect(CanvasScene(flow: flow, devices: CanvasDeviceNames(devices: renamed)).node("dim")?.subtitle
            == "Table Lights · Brightness → 40%")
    }
}

/// A small Home for node text: two devices named "Back Door" in one room (so the type is added, D-87).
enum DeviceTexts {
    static let lightsID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000011:00000043-0000-1000-8000-0026BB765291"
    static let climateID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000007:0000008A-0000-1000-8000-0026BB765291"
    static let motionID = "homekit:M:S"
    static let lockID = "homekit:L:S"
    static let contactID = "homekit:C:S"

    static func device(_ id: String, _ name: String, room: String?, type: DeviceType) -> Device {
        Device(
            id: DeviceID(rawValue: id) ?? DeviceID(backend: "homekit", accessory: "x", service: "y"),
            backend: "homekit", name: name, room: room, type: type, capabilities: [],
            reachable: true, lastSeen: nil, state: [:]
        )
    }

    static let all: [Device] = [
        device(lightsID, "Dining Lights", room: "Dining Room", type: .light),
        device(climateID, "Bathroom Climate", room: "Bathroom", type: .sensor),
        device(motionID, "Entry Motion", room: "Hall", type: .sensor),
        device(lockID, "Back Door", room: "Kitchen", type: .lock),
        device(contactID, "Back Door", room: "Kitchen", type: .door),
    ]

    static let names = CanvasDeviceNames(devices: all)
}

@Suite("Canvas subtitles: custom capability aliases (ADR 0037, D-132)")
struct CanvasSubtitleAliasTests {
    private static let consumptionID = "E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C"
    private static let eveID = DeviceID(backend: "homekit", accessory: "EVE", service: "S")
    private static let eve = Device(
        id: eveID, backend: "homekit", name: "Eve Energy", room: "Living Room", type: .outlet,
        capabilities: [.onOff, .custom(consumptionID)], reachable: true, lastSeen: nil, state: [:]
    )
    private static let aliases = CapabilityAliasTable([CapabilityAlias(
        characteristic: consumptionID, name: "Consumption", unit: "W", kind: .number(min: 0, max: 3680, step: 0.1)
    )])
    /// Wide enough that nothing is shortened.
    private static var wide: CanvasTextMeasure {
        CanvasTextMeasure(availableWidth: 10000) { CGFloat($0.count) }
    }

    private func line(_ type: ActionType, _ config: [String: JSONValue], aliases: CapabilityAliasTable) -> String {
        CanvasSubtitles.subtitle(
            for: Action(slug: "a", type: type, name: "A", config: config),
            devices: CanvasDeviceNames(devices: [Self.eve]), aliases: aliases, measure: Self.wide
        ).text
    }

    private var trigger: [String: JSONValue] {
        [
            "device_id": .string(Self.eveID.rawValue), "capability": .string("custom(\(Self.consumptionID))"),
            "condition": "greater_than", "value": 120,
        ]
    }

    @Test("a named custom reads the alias name and the value with its unit")
    func named() {
        #expect(line(.deviceEvent, trigger, aliases: Self.aliases) == "Eve Energy · Consumption is above 120 W")
        let set: [String: JSONValue] = [
            "device_id": .string(Self.eveID.rawValue), "capability": .string("custom(\(Self.consumptionID))"),
            "value": 5,
        ]
        #expect(line(.deviceAction, set, aliases: Self.aliases) == "Eve Energy · Consumption → 5 W")
        var get = set
        get["mode"] = "get"
        get["value"] = nil
        #expect(line(.deviceAction, get, aliases: Self.aliases) == "Get · Consumption · Eve Energy")
    }

    @Test("the alias table comes with the devices: the canvas names a custom without being handed one")
    func aliasesFromTheDevices() {
        let aliased = CapabilityAliasTable(Self.aliases.aliases).apply(to: Self.eve)
        let names = CanvasDeviceNames(devices: [aliased])
        #expect(names.aliases == Self.aliases)
        #expect(names != CanvasDeviceNames(devices: [Self.eve]), "a renamed alias redraws the nodes")
        let text = CanvasSubtitles.subtitle(
            for: Action(slug: "a", type: .deviceEvent, name: "A", config: trigger), devices: names, measure: Self.wide
        ).text
        #expect(text == "Eve Energy · Consumption is above 120 W")
    }

    @Test("an unnamed custom reads the D-89 fallback and the raw value")
    func unnamed() {
        #expect(line(.deviceEvent, trigger, aliases: .empty) == "Eve Energy · Characteristic E9A1C40D is above 120")
    }

    @Test("a template value stays as written beside an alias")
    func template() {
        var config = trigger
        config["value"] = "{{ limit }}"
        #expect(line(.deviceEvent, config, aliases: Self.aliases) == "Eve Energy · Consumption is above {{ limit }}")
    }
}
