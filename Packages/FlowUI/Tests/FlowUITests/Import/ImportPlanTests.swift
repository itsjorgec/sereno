// ImportPlanTests — decode, validate, device ranking, credentials, backup detection and the conflict diff of the
// import sheet's plan (PRD §10, ADR 0029 §1).

import DeviceKit
import FlowEngine
import FlowFormat
@testable import FlowUI
import Foundation
import Testing

@Suite("Import plan")
struct ImportPlanTests {
    private func plan(
        _ document: FlowDocument = ImportFixtures.document(),
        devices: [Device] = ImportFixtures.devices,
        names: [String] = [],
        existing: Flow? = nil
    ) throws -> FlowImportPlan {
        let plan = try ImportPlan.make(
            data: ImportFixtures.data(document), devices: devices, credentialNames: names
        ) { slug in existing?.slug == slug ? existing : nil }
        return try #require(plan.flowPlan)
    }

    private func row(_ plan: FlowImportPlan, _ ref: Slug) throws -> ImportDeviceRow {
        try #require(plan.deviceRows.first { $0.ref == ref })
    }

    // MARK: App version

    @Test("a document that needs a newer Sereno is refused before the mapping sheet; an older minimum passes")
    func appVersionGate() throws {
        var tooNew = ImportFixtures.document()
        tooNew.requires = .init(appMinVersion: "9.0.0", backends: ["homekit"])
        #expect(throws: FlowFormatError.requiresNewerApp(required: "9.0.0")) { try plan(tooNew) }

        var older = ImportFixtures.document()
        older.requires = .init(appMinVersion: "0.1.0", backends: ["homekit"])
        #expect(try plan(older).document.requires?.appMinVersion == "0.1.0")
    }

    // MARK: Devices

    @Test("one row per device ref, sorted by ref, with hint, type and capabilities")
    func rows() throws {
        let plan = try plan()
        #expect(plan.deviceRows.map(\.ref) == ["hall_motion", "lamp"])
        let lamp = try row(plan, "lamp")
        #expect(lamp.hint == "Living Room · Lamp")
        #expect(lamp.type == "light")
        #expect(lamp.capabilities == ["on_off", "brightness"])
        #expect(lamp.candidates.count == ImportFixtures.devices.count)
    }

    @Test("candidates rank type + capability superset, then type, then the rest; each by room then name")
    func ranking() throws {
        let lamp = try row(plan(), "lamp")
        #expect(lamp.candidates.map(\.name) == [
            "Bedside", "Living Room Lamp", // exact: Bedroom < Living Room
            "Ceiling", // light without brightness
            "Bedroom Climate", "Hall Motion", "Front Door", "Plug", // rest: Bedroom, Hallway, then no room by name
        ])
        #expect(lamp.exactMatchCount == 2)
        #expect(lamp.typeMatchCount == 3)
    }

    @Test("a single exact match is preselected; two exact matches preselect nothing")
    func preselection() throws {
        let plan = try plan()
        #expect(try row(plan, "hall_motion").selection == DeviceFixtures.motion.id)
        #expect(try row(plan, "lamp").selection == nil)
        let single = try self.plan(devices: DeviceFixtures.all + [ImportFixtures.kitchenLight])
        #expect(try row(single, "lamp").selection == DeviceFixtures.lamp.id)
    }

    @Test("a type match without the capabilities is never preselected")
    func noPreselectionWithoutCapabilities() throws {
        let plan = try plan(devices: [ImportFixtures.kitchenLight, ImportFixtures.outlet])
        let lamp = try row(plan, "lamp")
        #expect(lamp.exactMatchCount == 0)
        #expect(lamp.typeMatchCount == 1)
        #expect(lamp.selection == nil)
        #expect(lamp.candidates.map(\.name) == ["Ceiling", "Plug"])
    }

    @Test("the popup groups the type matches as Suggested, then the rest by room with No room last")
    func menuSections() throws {
        let lamp = try row(plan(), "lamp")
        #expect(lamp.menuSections.map(\.title) == ["Suggested", "Bedroom", "Hallway", DeviceListing.noRoomTitle])
        #expect(lamp.menuSections[0].devices.map(\.name) == ["Bedside", "Living Room Lamp", "Ceiling"])
        #expect(lamp.menuSections[3].devices.map(\.name) == ["Front Door", "Plug"])
        let none = try row(plan(devices: [ImportFixtures.outlet]), "lamp")
        #expect(none.menuSections.map(\.title) == [DeviceListing.noRoomTitle])
    }

    @Test("no devices: every ref is unmapped with no candidates")
    func noDevices() throws {
        let plan = try plan(devices: [])
        #expect(plan.deviceRows.allSatisfy { $0.candidates.isEmpty && $0.selection == nil })
        #expect(plan.mapping.devices.isEmpty)
    }

    // MARK: Mapping

    @Test("the mapping carries the selections; an unmapped ref keeps its $device string")
    func mappingResolution() throws {
        var plan = try plan()
        #expect(plan.mapping.devices == ["hall_motion": DeviceFixtures.motion.id.rawValue])
        let flow = try plan.importedFlow()
        #expect(flow.action("motion")?.config["device_id"] == .string(DeviceFixtures.motion.id.rawValue))
        #expect(flow.action("lamp")?.config["device_id"] == "$device.lamp")
        #expect(!flow.enabled)

        plan.select(ImportFixtures.bedroomLight.id, for: "lamp")
        plan.select(nil, for: "hall_motion")
        let remapped = try plan.importedFlow()
        #expect(remapped.action("lamp")?.config["device_id"] == .string(ImportFixtures.bedroomLight.id.rawValue))
        #expect(remapped.action("motion")?.config["device_id"] == "$device.hall_motion")
    }

    // MARK: Credentials

    @Test("credential rows say present or missing by name")
    func credentials() throws {
        let document = ImportFixtures.document(credentials: ["hub_token", "weather_key"])
        let plan = try plan(document, names: ["hub_token", "other"])
        #expect(plan.credentialRows == [
            ImportCredentialRow(name: "hub_token", present: true),
            ImportCredentialRow(name: "weather_key", present: false),
        ])
    }

    // MARK: Validation

    @Test("warnings are listed and do not block")
    func warningsOnly() throws {
        var document = ImportFixtures.document()
        document.actions.append(.init(slug: "orphan", type: .transform, name: "Orphan", config: ["template": [:]]))
        let plan = try plan(document)
        #expect(!plan.blocked)
        #expect(plan.errors.isEmpty)
        #expect(plan.warnings.contains { $0.code == .unreachableAction })
        #expect(throws: Never.self) { try plan.importedFlow() }
    }

    @Test("errors block the import and importedFlow throws")
    func blocked() throws {
        let plan = try plan(ImportFixtures.document(extraEdges: [Edge(from: "call", to: "ghost")]))
        #expect(plan.blocked)
        #expect(plan.errors.contains { $0.code == .edgeToUnknownAction })
        #expect(throws: FlowFormatError.self) { try plan.importedFlow() }
    }

    @Test("a valid document has neither errors nor warnings")
    func clean() throws {
        let plan = try plan()
        #expect(plan.issues.isEmpty)
        #expect(plan.conflict == nil)
        #expect(plan.resolution == .copy)
        #expect(plan.replacingID == nil)
    }

    // MARK: Files

    @Test("a sereno.backup is recognised and its Flows counted")
    func backup() throws {
        let json = #"{"format":"sereno.backup","format_version":1,"flows":[{},{},{}],"settings":{}}"#
        let plan = try ImportPlan.make(data: Data(json.utf8), devices: [], credentialNames: []) { _ in nil }
        #expect(plan == .backup(flowCount: 3))
        #expect(plan.flowPlan == nil)
        let empty = try ImportPlan.make(
            data: Data(#"{"format":"sereno.backup"}"#.utf8), devices: [], credentialNames: []
        ) { _ in nil }
        #expect(empty == .backup(flowCount: 0))
    }

    @Test("garbage, a wrong format and an oversized file throw")
    func unreadable() {
        #expect(throws: FlowFormatError.self) {
            try ImportPlan.make(data: Data("not json".utf8), devices: [], credentialNames: []) { _ in nil }
        }
        #expect(throws: FlowFormatError.wrongFormat(found: "sereno.diagnostics")) {
            let json = #"{"format":"sereno.diagnostics","format_version":1,"#
                + #""flow":{"slug":"a","name":"A"},"actions":[],"edges":[]}"#
            return try ImportPlan.make(data: Data(json.utf8), devices: [], credentialNames: []) { _ in nil }
        }
        #expect(throws: ImportFileError.tooLarge) {
            try ImportPlan.make(
                data: Data(count: ImportPlan.maxFileBytes + 1), devices: [], credentialNames: []
            ) { _ in nil }
        }
    }

    @Test("only .json URLs are accepted")
    func accepts() {
        #expect(ImportPlan.accepts(URL(filePath: "/tmp/evening.flow.json")))
        #expect(ImportPlan.accepts(URL(filePath: "/tmp/BACKUP.JSON")))
        #expect(!ImportPlan.accepts(URL(filePath: "/tmp/evening.csv")))
        #expect(!ImportPlan.accepts(URL(filePath: "/tmp/json")))
    }

    // MARK: Conflict

    @Test("a stored Flow with the slug gives a conflict whose diff follows the mapping")
    func conflict() throws {
        var mapping = try plan()
        mapping.select(DeviceFixtures.lamp.id, for: "lamp")
        var existing = try mapping.importedFlow()
        existing.id = FlowID()
        existing.enabled = true
        existing.actions.removeLast()
        existing.edges.removeLast()

        var plan = try plan(existing: existing)
        let conflict = try #require(plan.conflict)
        #expect(conflict.existing.id == existing.id)
        #expect(conflict.diff.actionsAdded == ["call"])
        #expect(conflict.diff.edgesAdded == [Edge(from: "lamp", to: "call")])
        #expect(conflict.diff.actionsChanged.map(\.slug) == ["lamp"], "the lamp is unmapped in the plan")
        #expect(conflict.diff.actionsChanged.first?.changedKeys == ["config.device_id"])

        plan.select(DeviceFixtures.lamp.id, for: "lamp")
        #expect(plan.conflict?.diff.actionsChanged.isEmpty == true)
        #expect(plan.conflict?.diff.actionsAdded == ["call"])
    }

    @Test("Replace targets the stored id; Import as copy does not")
    func resolution() throws {
        let existing = Flow(slug: "evening", name: "Old")
        var plan = try plan(existing: existing)
        #expect(plan.resolution == .copy)
        #expect(plan.replacingID == nil)
        #expect(try plan.importedFlow().id != existing.id)
        plan.resolution = .replace
        #expect(plan.replacingID == existing.id)
        #expect(try plan.importedFlow().id == existing.id)
        #expect(plan.conflict?.diff.headerChanges == ["name"])
    }

    // MARK: What it does (D-134, security review 2026-11-15)

    /// A webhook (no secret) → unlock the front door → open the garage → an insecure call that sends a token → a
    /// lamp write to a raw device id; `device_refs` declares only the door and the garage.
    private static func risky(rawID: String = "6F1A2B3C-0000-4000-8000-ABCDEF012345") -> FlowDocument {
        FlowDocument(
            flow: .init(slug: "movie", name: "Movie"),
            actions: [
                .init(slug: "hook", type: .webhook, name: "Hook", config: ["path": "movie"]),
                .init(
                    slug: "unlock", type: .deviceAction, name: "Unlock",
                    config: ["device_id": "$device.front_door", "capability": "lock", "value": "unsecured"],
                    position: Point(x: 0, y: 140)
                ),
                .init(
                    slug: "garage", type: .deviceAction, name: "Garage",
                    config: ["device_id": "$device.garage", "capability": "target_position", "value": 100],
                    position: Point(x: 0, y: 280)
                ),
                .init(
                    slug: "call", type: .httpRequest, name: "Call",
                    config: [
                        "url": "https://192.168.1.20:8443/scene",
                        "insecure_tls": true,
                        "headers": ["Authorization": "Bearer {{ credentials.slack_token }}"],
                    ],
                    position: Point(x: 0, y: 420)
                ),
                .init(
                    slug: "lamp", type: .deviceAction, name: "Lamp",
                    config: ["device_id": .string(rawID), "capability": "on_off", "value": true],
                    position: Point(x: 0, y: 560)
                ),
            ],
            edges: [
                Edge(from: "hook", to: "unlock"), Edge(from: "unlock", to: "garage"),
                Edge(from: "garage", to: "call"), Edge(from: "call", to: "lamp"),
            ],
            deviceRefs: [
                "front_door": .init(type: "lock", capabilities: ["lock"], hint: "Front Door"),
                "garage": .init(type: "garage_door", capabilities: ["target_position"], hint: "Garage"),
            ],
            credentialRefs: ["slack_token"]
        )
    }

    @Test("the summary reads the configs: writes, hosts, credentials sent, webhooks and raw ids")
    func summaryLines() throws {
        let summary = try plan(Self.risky()).summary
        #expect(summary.lines.map(\.kind) == [.writes, .calls, .credentials, .webhooks, .rawDeviceID])
        let writes = try #require(summary.line(.writes))
        #expect(writes.text == "Writes to: Front Door (lock), Garage (target position), a raw device id (on / off)")
        #expect(writes.isWarning, "a lock or garage door write is drawn in the warning colour")
        let calls = try #require(summary.line(.calls))
        #expect(calls.text == "Calls: 192.168.1.20:8443 (insecure TLS)")
        #expect(calls.isWarning)
        #expect(summary.line(.credentials)?.text == "Sends credentials: slack_token → 192.168.1.20:8443")
        #expect(summary.line(.credentials)?.isWarning == false)
        #expect(summary.line(.webhooks)?.text == "Webhooks: /hooks/movie (no secret: Sereno generates one)")
        let raw = try #require(summary.line(.rawDeviceID))
        #expect(raw.text.hasSuffix(": Lamp"))
        #expect(raw.isWarning)
    }

    @Test("the summary names the mapped device; a lamp-only Flow has no warning")
    func summaryFollowsMapping() throws {
        var plan = try plan()
        #expect(plan.summary.line(.writes)?.text == "Writes to: Living Room · Lamp (on / off)")
        plan.select(DeviceFixtures.lamp.id, for: "lamp")
        let writes = try #require(plan.summary.line(.writes))
        #expect(writes.text == "Writes to: Living Room Lamp (on / off)")
        #expect(!writes.isWarning)
        #expect(plan.summary.line(.calls)?.text == "Calls: example.com")
        #expect(plan.summary.line(.credentials)?.text == "Sends credentials: hub_token → example.com")
        #expect(plan.summary.line(.rawDeviceID) == nil)
        #expect(plan.summary.line(.webhooks) == nil)
    }

    @Test("a target position write is sensitive on a garage door or any device only")
    func sensitiveWrites() {
        #expect(ImportSummary.isSensitive(capability: "lock", deviceType: nil))
        #expect(ImportSummary.isSensitive(capability: "security_system", deviceType: "security_system"))
        #expect(ImportSummary.isSensitive(capability: "target_position", deviceType: "garage_door"))
        #expect(ImportSummary.isSensitive(capability: "target_position", deviceType: "any"))
        #expect(!ImportSummary.isSensitive(capability: "target_position", deviceType: "window_covering"))
        #expect(!ImportSummary.isSensitive(capability: "on_off", deviceType: "lock"))
        let custom = "custom(E863F10A-079E-48FF-8F27-9C2605A29F52)"
        #expect(ImportSummary.isSensitive(capability: custom, deviceType: "lock"))
        #expect(ImportSummary.isSensitive(capability: custom, deviceType: "garage_door"))
        #expect(ImportSummary.isSensitive(capability: custom, deviceType: "any"))
        #expect(!ImportSummary.isSensitive(capability: custom, deviceType: "light"))
        #expect(!ImportSummary.isSensitive(capability: custom, deviceType: nil))
    }

    @Test("hosts: a literal host, a templated host, userinfo dropped, a fragment at most")
    func hosts() {
        #expect(ImportSummary.host(ofURL: "https://api.slack.com/x/{{ trigger.id }}") == "api.slack.com")
        #expect(ImportSummary.host(ofURL: "https://{{ env.host }}/x") == "an address chosen when it runs")
        #expect(ImportSummary.host(ofURL: "https://api.{{ env.zone }}.com/x") == "an address chosen when it runs")
        #expect(ImportSummary.host(ofURL: "{{ trigger.url }}") == "an address chosen when it runs")
        #expect(ImportSummary.host(ofURL: "http://user:secret@10.0.0.2/x") == "10.0.0.2")
        let long = "https://" + String(repeating: "a", count: 300) + ".com/"
        #expect(ImportSummary.host(ofURL: long).count == FlowFormat.displayFragmentLimit + 1)
    }

    @Test("a get-mode Device Action is not a write; a webhook with a secret has no note; items cap at six")
    func summaryEdges() throws {
        var document = Self.risky()
        document.actions[1].config["mode"] = "get"
        document.actions[0].config["secret"] = "hook_secret"
        let summary = try plan(document).summary
        #expect(summary.line(.writes)?.text.contains("Front Door") == false)
        #expect(summary.line(.webhooks)?.text == "Webhooks: /hooks/movie")
        #expect(ImportSummary.list((1 ... 8).map(String.init)) == "1, 2, 3, 4, 5, 6, +2")
    }
}
