// FlowExporterTests — building a `.flow.json` document from a `Flow` (PRD §10).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("FlowExporter")
struct FlowExporterTests {
    /// Imports the sample document with a mapping, then exports it back with a closure that maps
    /// the same two real ids back to their original refs — the round trip an export/import cycle
    /// through a mapping sheet should be.
    @Test func exportRoundTripsSampleFlowExceptNormalisedFields() throws {
        let original = try FlowFormat.decode(Fixtures.data("sample-flow.flow.json"))
        let originalDeviceRefs = try #require(original.deviceRefs)
        let motionRef = try #require(originalDeviceRefs["living_room_motion"])
        let lampRef = try #require(originalDeviceRefs["living_room_lamp"])

        let motionID = "homekit:AAAA-AAAA:1111"
        let lampID = "homekit:BBBB-BBBB:2222"
        let mapping = DeviceMapping(devices: [
            "living_room_motion": motionID,
            "living_room_lamp": lampID,
        ])
        let flow = try FlowImporter.flow(from: original, mapping: mapping)

        let byRealID: [String: (ref: Slug, device: FlowDocument.DeviceRef)] = [
            motionID: (ref: "living_room_motion", device: motionRef),
            lampID: (ref: "living_room_lamp", device: lampRef),
        ]
        let exported = try FlowExporter.document(from: flow) { byRealID[$0] }

        // Envelope and flow header.
        #expect(exported.format == original.format)
        #expect(exported.formatVersion == original.formatVersion)
        #expect(exported.flow.slug == original.flow.slug)
        #expect(exported.flow.name == original.flow.name)
        #expect((exported.flow.description ?? "") == (original.flow.description ?? ""))
        #expect((exported.flow.tags ?? []) == (original.flow.tags ?? []))
        #expect(exported.flow.returnAction == original.flow.returnAction)

        // Actions: slug/type/name/config/position exactly; notes/enabled normalised (absent vs.
        // present-but-default) compare equal once that default is folded back in.
        #expect(exported.actions.count == original.actions.count)
        for (exportedAction, originalAction) in zip(exported.actions, original.actions) {
            #expect(exportedAction.slug == originalAction.slug)
            #expect(exportedAction.type == originalAction.type)
            #expect(exportedAction.name == originalAction.name)
            #expect(exportedAction.config == originalAction.config)
            #expect(exportedAction.position == originalAction.position)
            #expect((exportedAction.notes ?? "") == (originalAction.notes ?? ""))
            #expect((exportedAction.enabled ?? true) == (originalAction.enabled ?? true))
        }

        // Edges, device refs, credential refs, requires.
        #expect(exported.edges == original.edges)
        #expect(exported.deviceRefs == original.deviceRefs)
        #expect(exported.credentialRefs == original.credentialRefs)
        #expect(exported.requires == original.requires)

        // Never a raw device id in the result.
        let encoded = try FlowFormat.encode(exported)
        let text = try #require(String(data: encoded, encoding: .utf8))
        #expect(!text.contains("homekit:"))
    }

    @Test func exportingUnmappedRawDeviceIDThrows() throws {
        let flow = Flow(
            slug: "test_flow",
            name: "Test Flow",
            actions: [
                Action(
                    slug: "turn_on",
                    type: .deviceAction,
                    name: "Turn on",
                    config: [
                        "device_id": "homekit:UNKNOWN-UNKNOWN:0000",
                        "capability": "on_off",
                        "value": true,
                    ]
                ),
            ]
        )
        #expect(throws: FlowFormatError.unmappedDevice(id: "homekit:UNKNOWN-UNKNOWN:0000")) {
            _ = try FlowExporter.document(from: flow) { _ in nil }
        }
    }

    @Test func exportKeepsTheAnyDeviceSentinel() throws {
        let flow = Flow(
            slug: "humidity_history",
            name: "Humidity history",
            actions: [
                Action(
                    slug: "humidity",
                    type: .deviceEvent,
                    name: "Humidity",
                    config: ["device_id": "any", "capability": "humidity"]
                ),
            ]
        )
        let exported = try FlowExporter.document(from: flow) { _ in nil }
        #expect(exported.actions.first?.config["device_id"] == "any")
        #expect(exported.deviceRefs == nil)
        let imported = try FlowImporter.flow(from: exported, mapping: DeviceMapping(devices: [:]))
        #expect(imported.actions.first?.config["device_id"] == "any")
    }

    @Test func exportOmitsEmptyNotesAndTrueEnabled() throws {
        let flow = Flow(
            slug: "test_flow",
            name: "Test Flow",
            actions: [
                Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "interval", "expression": "1m"]),
            ]
        )
        let document = try FlowExporter.document(from: flow) { _ in nil }
        let action = try #require(document.actions.first)
        #expect(action.notes == nil)
        #expect(action.enabled == nil)
    }

    @Test("a raw device id nested anywhere in a config is refused (PRD §10)")
    func nestedRawDeviceIDIsRefused() throws {
        let rawID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291"
        let flow = Flow(
            slug: "leaky",
            name: "Leaky",
            actions: [
                Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "interval", "expression": "1m"]),
                Action(
                    slug: "build",
                    type: .transform,
                    name: "Build",
                    config: ["mode": "build", "template": ["nested": ["device": .string(rawID)]]]
                ),
            ],
            edges: [Edge(from: "tick", port: .default, to: "build")]
        )
        #expect(throws: FlowFormatError.unmappedDevice(id: rawID)) {
            try FlowExporter.document(from: flow) { _ in nil }
        }
        #expect(FlowExporter.firstRawDeviceID(in: ["a": ["$device.lamp", "plain text", 42]]) == nil)
    }
}

/// ADR 0034 §8: an export that names a capability set v2 slug requires the version that ships it.
@Suite("FlowExporter app_min_version (ADR 0034 §8)")
struct FlowExporterAppMinVersionTests {
    static func flow(_ type: ActionType, capability: String) -> Flow {
        Flow(slug: "fan", name: "Fan", actions: [
            Action(
                slug: "step",
                type: type,
                name: "Step",
                config: ["device_id": "any", "capability": .string(capability)]
            ),
        ])
    }

    @Test("a Device Event or Device Action on a new slug raises it; anything else keeps the floor")
    func raisesForNewSlugs() throws {
        let cases: [(Flow, String)] = [
            (Self.flow(.deviceEvent, capability: "fan_speed"), FlowFormat.capabilitySetV2AppMinVersion),
            (Self.flow(.deviceAction, capability: "pm2_5"), FlowFormat.capabilitySetV2AppMinVersion),
            (Self.flow(.deviceEvent, capability: "humidity"), FlowFormat.exportedAppMinVersion),
            (
                Self.flow(.deviceEvent, capability: "custom(00000029-0000-1000-8000-0026BB765291)"),
                FlowFormat.exportedAppMinVersion
            ),
            (Self.flow(.transform, capability: "fan_speed"), FlowFormat.exportedAppMinVersion),
        ]
        for (flow, version) in cases {
            let document = try FlowExporter.document(from: flow) { _ in nil }
            #expect(document.requires?.appMinVersion == version, "\(flow.actions[0].config)")
        }
        #expect(FlowFormat.capabilitySetV2AppMinVersion != FlowFormat.exportedAppMinVersion)
        #expect(FlowFormat.capabilitySetV2Slugs.count == 29)
    }

    @Test("the raised version survives encoding")
    func encoded() throws {
        let document = try FlowExporter.document(from: Self.flow(.deviceAction, capability: "position")) { _ in nil }
        let decoded = try FlowFormat.decode(FlowFormat.encode(document))
        #expect(decoded.requires?.appMinVersion == "0.2.0")
    }
}
