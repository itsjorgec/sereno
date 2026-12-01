// FlowHomesTests — a Flow's home, its device uses and webhook paths, and the per-home validation context
// (ADR 0041 §3, §4). Invented homes and devices only.

@testable import FlowEngine
import Foundation
import Testing

@Suite("Flow: homes (ADR 0041)")
struct FlowHomesTests {
    static let homeA = HomeID("home-a")
    static let beach = HomeID("beach-house")
    static let lamp = "homekit:LAMP-A:1"
    static let porch = "homekit:PORCH-B:1"

    static func trigger(_ device: String = lamp) -> Action {
        Action(
            slug: "motion", type: .deviceEvent, name: "Motion",
            config: ["device_id": .string(device), "capability": "on_off", "condition": "changed"]
        )
    }

    static func get(_ devices: [String]) -> Action {
        Action(
            slug: "read", type: .deviceAction, name: "Read",
            config: ["mode": "get", "device_ids": .array(devices.map(JSONValue.string)), "capability": "on_off"]
        )
    }

    static func webhook(_ path: String, slug: Slug = "hook") -> Action {
        Action(slug: slug, type: .webhook, name: "Hook", config: ["path": .string(path)])
    }

    static func flow(_ slug: Slug, home: HomeID?, _ actions: [Action]) -> Flow {
        Flow(slug: slug, name: slug.rawValue, actions: actions, homeID: home)
    }

    // MARK: Model

    @Test("home_id round-trips through Codable and is left out when nil")
    func codable() throws {
        let homed = Self.flow("lamp", home: Self.beach, [])
        let data = try JSONEncoder().encode(homed)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["home_id"] as? String == "beach-house")
        #expect(try JSONDecoder().decode(Flow.self, from: data) == homed)
        let loose = try JSONEncoder().encode(Self.flow("lamp", home: nil, []))
        let looseObject = try #require(try JSONSerialization.jsonObject(with: loose) as? [String: Any])
        #expect(looseObject["home_id"] == nil)
        #expect(try JSONDecoder().decode(Flow.self, from: loose).homeID == nil)
    }

    @Test("device uses: device_id and device_ids, never any, empty, templates or repeats")
    func deviceUses() {
        let flow = Self.flow("mixed", home: Self.homeA, [
            Self.trigger(),
            Self.get([Self.lamp, Self.porch, Self.lamp, "", "{{ trigger.device.id }}"]),
            Action(slug: "any", type: .deviceAction, name: "Any", config: ["mode": "get", "device_id": "any"]),
            Action(slug: "note", type: .notify, name: "Note", config: ["device_id": 3]),
        ])
        #expect(flow.deviceUses == [
            Flow.DeviceUse(action: "motion", field: "device_id", deviceID: Self.lamp),
            Flow.DeviceUse(action: "read", field: "device_ids", deviceID: Self.lamp),
            Flow.DeviceUse(action: "read", field: "device_ids", deviceID: Self.porch),
        ])
    }

    @Test("webhook paths: every Webhook trigger's non-empty path, enabled or not")
    func webhookPaths() {
        var off = Self.webhook("second", slug: "off")
        off.enabled = false
        let flow = Self.flow("hooks", home: nil, [Self.webhook("first"), off, Self.webhook("", slug: "blank")])
        #expect(flow.webhookPaths == ["first", "second"])
    }

    // MARK: Context

    @Test("the per-home context: slugs of the Flow's own home, webhook paths of every other Flow")
    func contextForFlow() {
        let me = Self.flow("lights", home: Self.homeA, [Self.webhook("mine")])
        let library = [
            me,
            Self.flow("notify_all", home: Self.homeA, []),
            Self.flow("beach_only", home: Self.beach, [Self.webhook("beach")]),
            Self.flow("loose", home: nil, [Self.webhook("loose")]),
        ]
        let context = FlowValidationContext.forFlow(
            me, among: library, hasLocation: true, credentialNames: ["key"], deviceHomes: [Self.lamp: Self.homeA]
        )
        #expect(context.isKnown)
        #expect(context.hasLocation)
        #expect(context.credentialNames == ["key"])
        #expect(context.flowSlugs == ["notify_all"])
        #expect(context.webhookPaths == ["beach", "loose"])
        #expect(context.deviceHomes == [Self.lamp: Self.homeA])

        let unassigned = FlowValidationContext.forFlow(library[3], among: library, hasLocation: false)
        #expect(unassigned.flowSlugs.isEmpty, "a Flow with no home sees only the other Flows with no home")
        #expect(unassigned.webhookPaths == ["mine", "beach"])
    }

    @Test("unknown_flow: a target in another home is not in this Flow's home")
    func unknownFlowAcrossHomes() {
        let caller = Self.flow("caller", home: Self.homeA, [
            Self.webhook("c"),
            Action(slug: "call", type: .sendToFlow, name: "Call", config: ["target_flow": "notify_all"]),
        ])
        let library = [caller, Self.flow("notify_all", home: Self.beach, [])]
        let issue = caller.validate(context: .forFlow(caller, among: library, hasLocation: true))
            .first { $0.code == .unknownFlow }
        #expect(issue?.message.hasSuffix("this Flow's home.") == true)
        var loose = caller
        loose.homeID = nil
        #expect(loose.validate(context: FlowValidationContext(hasLocation: true)).first { $0.code == .unknownFlow }?
            .message.hasSuffix("this library.") == true)
    }

    @Test("device_in_other_home: one warning per step and field naming a device of another home")
    func deviceInOtherHome() {
        let flow = Self.flow("mixed", home: Self.homeA, [
            Self.trigger(Self.porch),
            Self.get([Self.lamp, Self.porch, "homekit:UNKNOWN:1"]),
        ])
        let homes = [Self.lamp: Self.homeA, Self.porch: Self.beach]
        let issues = flow.validate(context: FlowValidationContext(hasLocation: true, deviceHomes: homes))
            .filter { $0.code == .deviceInOtherHome }
        #expect(issues.map(\.action) == ["motion", "read"])
        #expect(issues.map(\.field) == ["device_id", "device_ids"])
        #expect(issues.allSatisfy { $0.severity == .warning })
        #expect(issues.allSatisfy { !$0.message.contains(Self.porch) && !$0.message.contains("beach") })
    }

    @Test("device_in_other_home: never for a Flow with no home, a device in its home, or without the context")
    func deviceInOtherHomeSilent() {
        let homes = [Self.lamp: Self.homeA, Self.porch: Self.beach]
        let loose = Self.flow("loose", home: nil, [Self.trigger(Self.porch)])
        let local = Self.flow("local", home: Self.homeA, [Self.trigger(Self.lamp)])
        let foreign = Self.flow("foreign", home: Self.homeA, [Self.trigger(Self.porch)])
        let context = FlowValidationContext(hasLocation: true, deviceHomes: homes)
        #expect(!loose.validate(context: context).contains { $0.code == .deviceInOtherHome })
        #expect(!local.validate(context: context).contains { $0.code == .deviceInOtherHome })
        #expect(!foreign.validate().contains { $0.code == .deviceInOtherHome })
        #expect(!foreign.validate(context: FlowValidationContext(hasLocation: true))
            .contains { $0.code == .deviceInOtherHome })
    }

    @Test("webhook_path_taken: an error when another Flow of any home has the path")
    func webhookPathTaken() {
        let mine = Self.flow("mine", home: Self.homeA, [Self.webhook("doorbell"), Self.webhook("free", slug: "free")])
        let other = Self.flow("other", home: Self.beach, [Self.webhook("doorbell")])
        let issues = mine.validate(context: .forFlow(mine, among: [mine, other], hasLocation: true))
            .filter { $0.code == .webhookPathTaken }
        #expect(issues.count == 1)
        #expect(issues.first?.severity == .error)
        #expect(issues.first?.action == "hook")
        #expect(issues.first?.field == "path")
        #expect(!mine.validate().contains { $0.code == .webhookPathTaken })
        #expect(
            !mine.validate(context: .forFlow(mine, among: [mine], hasLocation: true))
                .contains { $0.code == .webhookPathTaken },
            "a Flow never clashes with itself"
        )
    }

    @Test("the new codes keep their raw values")
    func rawValues() {
        #expect(FlowIssue.Code.deviceInOtherHome.rawValue == "device_in_other_home")
        #expect(FlowIssue.Code.webhookPathTaken.rawValue == "webhook_path_taken")
    }

    // MARK: Dashboards

    @Test("a dashboard's home is a row value: never encoded, a decoded dashboard is All homes")
    func dashboardHome() throws {
        let dashboard = Dashboard(slug: "beach", name: "Beach", homeID: Self.beach)
        #expect(dashboard.homeID == Self.beach)
        let data = try JSONEncoder().encode(dashboard)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["home_id"] == nil && object["home"] == nil)
        #expect(try JSONDecoder().decode(Dashboard.self, from: data).homeID == nil)
        let row = Dashboard(
            id: dashboard.id, slug: "beach", name: "Beach", description: nil, definition: dashboard.definition,
            homeID: Self.beach
        )
        #expect(row == dashboard)
        #expect(Dashboard.makeEmpty(slug: "all", name: "All").homeID == nil)
    }
}
