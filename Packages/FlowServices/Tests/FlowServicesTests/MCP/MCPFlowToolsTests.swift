// MCPFlowToolsTests — `tools/list`, `list_devices`, `list_flows`, `get_flow`, `validate_flow` and
// `create_or_update_flow` against the SimulatedBackend Home (ADR 0039 §4 tools 1 to 5).

import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("MCP tools: devices and Flows (ADR 0039 §4)", .timeLimit(.minutes(1)))
struct MCPFlowToolsTests {
    private func started() async throws -> MCPRuntimeHarness {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        return harness
    }

    // MARK: tools/list

    @Test("tools/list: the nineteen tools in the ADRs' order, each with title, description and a strict schema")
    func toolsList() async throws {
        let harness = try MCPRuntimeHarness()
        let result = try await harness.mcp.handle(method: "tools/list", params: ["cursor": "ignored"]).get()
        let tools = try #require(result["tools"]?.arrayValue)
        #expect(tools.compactMap { $0["name"]?.stringValue } == [
            "list_devices", "list_flows", "get_flow", "validate_flow", "create_or_update_flow", "list_runs", "get_run",
            "query_table", "runtime_status", "list_credentials", "list_commands", "list_docs", "read_doc",
            "list_dashboards", "get_dashboard", "validate_dashboard", "create_or_update_dashboard",
            "list_capability_aliases", "create_or_update_capability_alias",
        ])
        for tool in tools {
            #expect(tool["title"]?.stringValue?.isEmpty == false)
            #expect(tool["description"]?.stringValue?.isEmpty == false)
            let schema = try #require(tool["inputSchema"])
            #expect(schema["$schema"] == "https://json-schema.org/draft/2020-12/schema")
            #expect(schema["type"] == "object")
            #expect(schema["additionalProperties"] == false)
            for (name, property) in schema["properties"]?.objectValue ?? [:] {
                #expect(property["description"]?.stringValue?.isEmpty == false, "\(name)")
                #expect(property["type"] != nil, "\(name)")
            }
            #expect(tool["outputSchema"] == nil)
        }
    }

    // MARK: list_devices

    @Test("list_devices: every fixture device, sorted by room then name, with the documented fields")
    func listDevices() async throws {
        let harness = try await started()
        let answer = try await harness.call("list_devices")
        #expect(!answer.isError)
        let devices = try #require(answer.structured["devices"]?.arrayValue)
        // 19: the selected (here primary) home's devices only; Beach House's two are left out (ADR 0041 §8).
        #expect(answer.structured["count"] == 19)
        #expect(devices.count == 19)
        #expect(answer.structured["home"] == ["id": .string(MCPRuntimeHarness.homeA), "name": "Home A"])
        #expect(devices.first?["room"] == "Bedroom")
        #expect(devices.first?["name"] == "Bedroom Fan")
        let lamp = try #require(devices.first { $0["id"] == .string(MCPRuntimeHarness.lampID) })
        #expect(lamp["id"] == .string(MCPRuntimeHarness.lampID))
        #expect(lamp["backend"] == "homekit")
        #expect(lamp["type"] == "light")
        #expect(lamp["home"] == ["id": .string(MCPRuntimeHarness.homeA), "name": "Home A"])
        #expect(lamp["reachable"] == true)
        #expect(lamp["state"]?["brightness"] == 60)
        #expect(lamp["last_seen"]?.stringValue?.hasSuffix("Z") == true)
        #expect(lamp["capabilities"]?[0] == ["slug": "on_off", "read_only": false, "range": .null])
        #expect(lamp["hardware"] == nil)
        let plug = try #require(devices.first { $0["name"] == "TV Plug" })
        #expect(plug["aliases"]?["custom(E863F10C-079E-48FF-8F27-9C2605A29F52)"] == "Total Consumption")
        #expect(answer.text == answer.structured.description)
    }

    @Test("list_devices: room, type and capability filters combine")
    func listDevicesFiltered() async throws {
        let harness = try await started()
        let lights = try await harness.call("list_devices", ["type": "light"]).structured
        #expect(lights["count"] == 3)
        let kitchen = try await harness.call("list_devices", ["room": "Kitchen", "type": "light"]).structured
        #expect(kitchen["devices"]?[0]?["name"] == "Kitchen Lights")
        #expect(kitchen["count"] == 1)
        let colour = try await harness.call("list_devices", ["capability": "color_temperature"]).structured
        #expect(colour["count"] == 1)
        #expect(try await harness.call("list_devices", ["room": "Attic"]).structured["count"] == 0)
    }

    @Test("list_devices: a wrong argument is isError, not a protocol error")
    func listDevicesBadArguments() async throws {
        let harness = try await started()
        #expect(try await harness.call("list_devices", ["room": 4]).isError)
        #expect(try await harness.call("list_devices", ["colour": "red"]).isError)
    }

    // MARK: list_flows

    @Test("list_flows: each Flow with its health and its trigger issues, sorted by name")
    func listFlows() async throws {
        let harness = try await started()
        try await harness.save(Flow(slug: "zeta", name: "Zeta", enabled: false, actions: [
            Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "cron", "expression": "0 7 * * *"]),
        ]))
        let sunset = try await harness.save(Flow(slug: "dusk", name: "Dusk", enabled: true, actions: [
            Action(slug: "at_sunset", type: .schedule, name: "At sunset", config: ["mode": "sunset"]),
        ]))
        let answer = try await harness.call("list_flows")
        let flows = try #require(answer.structured["flows"]?.arrayValue)
        #expect(flows.map { $0["slug"] } == ["dusk", "zeta"])
        let dusk = try #require(flows.first)
        #expect(dusk["id"] == .string(sunset.id.description))
        #expect(dusk["enabled"] == true)
        #expect(dusk["trigger_type"] == "schedule")
        #expect(dusk["last_run_at"] == .null)
        #expect(dusk["runs_24h"] == 0)
        #expect(dusk["trigger_issues"]?[0]?["action_slug"] == "at_sunset")
        #expect(dusk["trigger_issues"]?[0]?["message"]?.stringValue?.isEmpty == false)
        #expect(flows.last?["trigger_issues"] == [])
    }

    // MARK: get_flow

    @Test("get_flow: the redacted symbolic document, device_map, enabled and version; by slug or by id")
    func getFlow() async throws {
        let harness = try await started()
        let saved = try await harness.save(Flow(slug: "lamp", name: "Lamp", enabled: false, actions: [
            Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "cron", "expression": "0 7 * * *"]),
            Action(slug: "on", type: .deviceAction, name: "On", config: [
                "device_id": .string(MCPRuntimeHarness.lampID), "capability": "on_off", "value": true,
            ]),
            Action(slug: "call", type: .httpRequest, name: "Call", config: [
                "method": "GET", "url": "https://example.com",
                "headers": [
                    "Authorization": "Bearer abcdefABCDEF0123456789abcdefXYZ",
                    "X-Key": "{{ credentials.api }}",
                ],
            ]),
        ], edges: [Edge(from: "tick", to: "on"), Edge(from: "on", to: "call")]))
        let answer = try await harness.call("get_flow", ["slug": "lamp"])
        #expect(!answer.isError)
        let document = answer.structured["document"]
        #expect(document?["format"] == "sereno.flow")
        let on = document?["actions"]?.arrayValue?.first { $0["slug"] == "on" }
        #expect(on?["config"]?["device_id"] == "$device.living_room_lamp")
        #expect(answer.structured["device_map"] == ["living_room_lamp": .string(MCPRuntimeHarness.lampID)])
        #expect(answer.structured["enabled"] == false)
        #expect(answer.structured["version"] == 1)
        let call = document?["actions"]?.arrayValue?.first { $0["slug"] == "call" }
        #expect(call?["config"]?["headers"]?["Authorization"] == .string(SecretRedactor.mask))
        #expect(call?["config"]?["headers"]?["X-Key"] == "{{ credentials.api }}")
        #expect(!answer.text.contains("abcdefABCDEF0123456789"))
        let byID = try await harness.call("get_flow", ["id": .string(saved.id.description)])
        #expect(byID.structured == answer.structured)
    }

    @Test("get_flow: neither or both of slug and id, or an unknown one, is isError")
    func getFlowErrors() async throws {
        let harness = try await started()
        #expect(try await harness.call("get_flow").isError)
        #expect(try await harness.call("get_flow", ["slug": "a", "id": "b"]).isError)
        let unknown = try await harness.call("get_flow", ["slug": "nothing_here"])
        #expect(unknown.isError)
        #expect(unknown.text.contains("No Flow"))
        #expect(try await harness.call("get_flow", ["id": .string(UUID().uuidString)]).isError)
        #expect(try await harness.call("get_flow", ["slug": "Not A Slug"]).isError)
    }

    @Test("get_flow round-trips through create_or_update_flow with the returned device_map")
    func roundTrip() async throws {
        let harness = try await started()
        let created = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": ["lamp": .string(MCPRuntimeHarness.lampID)],
        ])
        #expect(!created.isError, "\(created.text)")
        let fetched = try await harness.call("get_flow", ["slug": "evening_lamp"])
        let replaced = try await harness.call("create_or_update_flow", [
            "document": fetched.structured["document"] ?? .null,
            "device_map": fetched.structured["device_map"] ?? .null,
            "replace_slug": "evening_lamp",
        ])
        #expect(!replaced.isError, "\(replaced.text)")
        #expect(replaced.structured["id"] == created.structured["id"])
        let flows = try #require(await harness.runtime.flowRepository)
        let stored = try #require(try await flows.flow(slug: "evening_lamp"))
        #expect(stored.version == 2)
        #expect(stored.action("lamp_on")?.config["device_id"] == .string(MCPRuntimeHarness.lampID))
        #expect(try await flows.allFlows().count == 1)
    }

    // MARK: validate_flow

    @Test("validate_flow: a clean document with its map is ok and saves nothing")
    func validateClean() async throws {
        let harness = try await started()
        let answer = try await harness.call("validate_flow", [
            "document": lampDocument(), "device_map": ["lamp": .string(MCPRuntimeHarness.lampID)],
        ])
        #expect(!answer.isError)
        #expect(answer.structured["ok"] == true)
        #expect(answer.structured["issues"] == [])
        #expect(try await #require(await harness.runtime.flowRepository).allFlows().isEmpty)
    }

    @Test("validate_flow: an unmapped ref is a warning, an unknown device id an error")
    func validateRefs() async throws {
        let harness = try await started()
        let unmapped = try await harness.call("validate_flow", ["document": lampDocument()])
        #expect(unmapped.structured["ok"] == true)
        #expect(unmapped.structured["issues"]?[0]?["severity"] == "warning")
        #expect(unmapped.structured["issues"]?[0]?["path"] == "device_map.lamp")
        #expect(unmapped.structured["issues"]?[0]?["message"]?.stringValue?.hasPrefix("unmapped") == true)
        let unknown = try await harness.call("validate_flow", [
            "document": lampDocument(), "device_map": ["lamp": "homekit:nope"],
        ])
        #expect(unknown.structured["ok"] == false)
        #expect(unknown.structured["issues"]?[0]?["severity"] == "error")
    }

    @Test("validate_flow: a broken document is findings, never isError; decode failures have an empty path")
    func validateBroken() async throws {
        let harness = try await started()
        guard case var .object(document) = lampDocument() else { return }
        document["edges"] = [["from": "lamp_on", "to": "nowhere"]]
        let graph = try await harness.call("validate_flow", ["document": .object(document)])
        #expect(!graph.isError)
        #expect(graph.structured["ok"] == false)
        #expect(graph.structured["issues"]?.arrayValue?.contains { $0["path"] == "edges.lamp_on->nowhere" } == true)
        document["surprise"] = true
        let decode = try await harness.call("validate_flow", ["document": .object(document)])
        #expect(decode.structured["ok"] == false)
        #expect(decode.structured["issues"]?[0]?["path"] == "")
        #expect(try await harness.call("validate_flow", ["document": "text"]).isError)
        #expect(try await #require(await harness.runtime.flowRepository).allFlows().isEmpty)
    }

    // MARK: create_or_update_flow

    @Test("create_or_update_flow: the Flow lands disabled with the mapped device and is applied")
    func createLandsDisabled() async throws {
        let harness = try await started()
        let answer = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": ["lamp": .string(MCPRuntimeHarness.lampID)],
        ])
        #expect(!answer.isError, "\(answer.text)")
        #expect(answer.structured["slug"] == "evening_lamp")
        #expect(answer.structured["name"] == "Evening lamp")
        #expect(answer.structured["enabled"] == false)
        #expect(answer.structured["warnings"] == [])
        let flows = try #require(await harness.runtime.flowRepository)
        let stored = try #require(try await flows.flow(slug: "evening_lamp"))
        #expect(!stored.enabled)
        #expect(answer.structured["id"] == .string(stored.id.description))
        #expect(await harness.runtime.status.flowCount == 1)
        #expect(await harness.runtime.status.enabledFlowCount == 0)
    }

    @Test("create_or_update_flow: a save publishes flowsChangedInStore with the saved id, create and replace")
    func saveAnnouncesChange() async throws {
        let harness = try await started()
        let events = harness.runtime.events()
        let received = Task { () -> [[FlowID]] in
            var seen: [[FlowID]] = []
            for await event in events {
                if case let .flowsChangedInStore(ids) = event {
                    seen.append(ids)
                    if seen.count == 2 {
                        break
                    }
                }
            }
            return seen
        }
        let created = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": ["lamp": .string(MCPRuntimeHarness.lampID)],
        ])
        #expect(!created.isError, "\(created.text)")
        let replaced = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": ["lamp": .string(MCPRuntimeHarness.lampID)],
            "replace_slug": "evening_lamp",
        ])
        #expect(!replaced.isError, "\(replaced.text)")
        let seen = await received.value
        let flows = try #require(await harness.runtime.flowRepository)
        let stored = try #require(try await flows.flow(slug: "evening_lamp"))
        #expect(seen == [[stored.id], [stored.id]])
    }

    @Test("create_or_update_flow: an unmapped ref is isError with up to five ranked candidates")
    func createUnmapped() async throws {
        let harness = try await started()
        let answer = try await harness.call("create_or_update_flow", ["document": lampDocument(), "device_map": [:]])
        #expect(answer.isError)
        #expect(answer.text.contains("lamp"))
        let candidates = try #require(answer.structured["unmapped"]?[0]?["candidates"]?.arrayValue)
        #expect(candidates.count == 5)
        // The home's lights with on_off and brightness (Beach House's lamp is another home's), by room then name,
        // then the rest.
        #expect(candidates.prefix(3).map { $0["name"] } == ["Bedroom Lamp", "Kitchen Lights", "Living Room Lamp"])
        #expect(candidates.prefix(3).allSatisfy { $0["id"] != .string(MCPRuntimeHarness.beachLampID) })
        #expect(candidates[0]["type"] == "light")
        #expect(candidates[3]["type"] != "light")
        #expect(try await #require(await harness.runtime.flowRepository).allFlows().isEmpty)
    }

    @Test("candidate ranking: the same type with every capability, then the same type, then the rest")
    func candidateRanking() async throws {
        let harness = try await started()
        let devices = try await #require(await harness.runtime.deviceHub).devices()
        let ref = FlowDocument.DeviceRef(type: "light", capabilities: ["color_temperature"], hint: "")
        let ranked = MCPTools.candidates(for: ref, in: devices)
        #expect(ranked.map { $0["name"] } == [
            "Living Room Lamp", "Bedroom Lamp", "Kitchen Lights", "Living Room Lamp", "Bedroom Fan",
        ])
    }

    @Test("create_or_update_flow: a mapped id the hub does not know, or a document error, is isError")
    func createRefusesErrors() async throws {
        let harness = try await started()
        let unknown = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": ["lamp": "homekit:missing"],
        ])
        #expect(unknown.isError)
        #expect(unknown.text.contains("homekit:missing"))
        guard case var .object(document) = lampDocument() else { return }
        document["edges"] = [["from": "lamp_on", "to": "nowhere"]]
        let broken = try await harness.call("create_or_update_flow", [
            "document": .object(document), "device_map": ["lamp": .string(MCPRuntimeHarness.lampID)],
        ])
        #expect(broken.isError)
        #expect(broken.text.contains("edges.lamp_on->nowhere"))
        #expect(try await harness.call("create_or_update_flow", ["document": lampDocument()]).isError)
        #expect(try await #require(await harness.runtime.flowRepository).allFlows().isEmpty)
    }

    @Test("create_or_update_flow: an existing slug without replace_slug is isError")
    func createExistingSlug() async throws {
        let harness = try await started()
        let map: JSONValue = ["lamp": .string(MCPRuntimeHarness.lampID)]
        _ = try await harness.call("create_or_update_flow", ["document": lampDocument(), "device_map": map])
        let again = try await harness.call("create_or_update_flow", ["document": lampDocument(), "device_map": map])
        #expect(again.isError)
        #expect(again.text.contains("pass replace_slug"))
        #expect(try await #require(await harness.runtime.flowRepository).allFlows().count == 1)
    }

    @Test("create_or_update_flow: replace_slug replaces in place, keeps the id and stays disabled")
    func replaceKeepsDisabled() async throws {
        let harness = try await started()
        let map: JSONValue = ["lamp": .string(MCPRuntimeHarness.lampID)]
        let first = try await harness.call("create_or_update_flow", ["document": lampDocument(), "device_map": map])
        let renamed = lampDocument(name: "Evening lamp, later")
        let second = try await harness.call("create_or_update_flow", [
            "document": renamed, "device_map": ["lamp": .string(MCPRuntimeHarness.kitchenID)],
            "replace_slug": "evening_lamp",
        ])
        #expect(!second.isError, "\(second.text)")
        #expect(second.structured["id"] == first.structured["id"])
        #expect(second.structured["enabled"] == false)
        let flows = try #require(await harness.runtime.flowRepository)
        let stored = try #require(try await flows.flow(slug: "evening_lamp"))
        #expect(stored.name == "Evening lamp, later")
        #expect(stored.action("lamp_on")?.config["device_id"] == .string(MCPRuntimeHarness.kitchenID))
        #expect(!stored.enabled)
    }

    @Test("create_or_update_flow: replace_slug naming no Flow, or an enabled Flow, is isError and changes nothing")
    func replaceRefusals() async throws {
        let harness = try await started()
        let map: JSONValue = ["lamp": .string(MCPRuntimeHarness.lampID)]
        let missing = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": map, "replace_slug": "ghost",
        ])
        #expect(missing.isError)
        let live = try await harness.save(Flow(slug: "evening_lamp", name: "Live", enabled: true, actions: [
            Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "cron", "expression": "0 7 * * *"]),
        ]))
        let enabled = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": map, "replace_slug": "evening_lamp",
        ])
        #expect(enabled.isError)
        #expect(enabled.text.contains("disable it in the app first"))
        let flows = try #require(await harness.runtime.flowRepository)
        let stored = try #require(try await flows.flow(id: live.id))
        #expect(stored.enabled)
        #expect(stored.name == "Live")
        #expect(stored.version == live.version)
    }
}
