// MCPAliasToolsTests — `list_capability_aliases` and `create_or_update_capability_alias` (ADR 0044 §5, §6): the skill's
// Eve Energy aliases, Writable never turned on, aliases an enabled Flow uses (by slug or through Treat as) refused,
// Writable aliases refused, and no delete tool.

import DeviceKit
import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("MCP tools: capability aliases (ADR 0044)", .timeLimit(.minutes(1)))
struct MCPAliasToolsTests {
    /// The TV Plug of `Fixtures/devices.json` and its two vendor characteristics.
    static let plugID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000004:00000047-0000-1000-8000-0026BB765291"
    static let power = "E863F10D-079E-48FF-8F27-9C2605A29F52"
    static let total = "E863F10C-079E-48FF-8F27-9C2605A29F52"

    private func started() async throws -> MCPRuntimeHarness {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        return harness
    }

    static func alias(
        _ characteristic: String = power, name: String = "Consumption", unit: String? = "W",
        kind: JSONValue = ["number": ["min": 0]], treatAs: JSONValue = .null, writable: Bool = false
    ) -> JSONValue {
        var entry: [String: JSONValue] = [
            "characteristic": .string(characteristic), "name": .string(name), "kind": kind, "treat_as": treatAs,
            "writable": .bool(writable), "hidden": false,
        ]
        if let unit {
            entry["unit"] = .string(unit)
        }
        return .object(entry)
    }

    /// An enabled Flow whose Device Event watches `capability` on `device`.
    @discardableResult
    static func watcher(
        _ harness: MCPRuntimeHarness, slug: String, capability: String, device: String = plugID, enabled: Bool = true
    ) async throws -> Flow {
        try await harness.save(Flow(
            slug: #require(Slug(rawValue: slug)),
            name: "Watch \(slug)",
            enabled: enabled,
            actions: [
                Action(slug: "watch", type: .deviceEvent, name: "Watch", config: [
                    "device_id": .string(device), "capability": .string(capability),
                ]),
            ]
        ))
    }

    // MARK: list and the real fixture

    @Test("list_capability_aliases: none yet; unnamed lists the plug's two characteristics with HomeKit's name")
    func listEmpty() async throws {
        let harness = try await started()
        let answer = try await harness.call("list_capability_aliases")
        #expect(!answer.isError)
        #expect(answer.structured["aliases"] == [])
        let unnamed = try #require(answer.structured["unnamed"]?.arrayValue)
        let total = try #require(unnamed.first { $0["characteristic"] == .string(Self.total) })
        #expect(total["slug"] == .string("custom(\(Self.total))"))
        #expect(total["homekit_name"] == "Total Consumption")
        #expect(total["device_count"]?.intValue ?? 0 >= 1)
        #expect(unnamed.contains { $0["characteristic"] == .string(Self.power) && $0["homekit_name"] == .null })
    }

    @Test("the skill's Eve Energy aliases save one by one, Writable off, and list back as entries")
    func realFixture() async throws {
        let harness = try await started()
        let document = try MCPDashboardToolsTests.example("eve-energy.capability_aliases.json")
        let entries = try #require(document["aliases"]?.arrayValue)
        for entry in entries {
            let answer = try await harness.call("create_or_update_capability_alias", ["alias": entry])
            #expect(!answer.isError, "\(answer.text)")
            #expect(answer.structured["created"] == true)
            #expect(answer.structured["writable"] == false)
        }
        let listed = try await harness.call("list_capability_aliases").structured
        let aliases = try #require(listed["aliases"]?.arrayValue)
        #expect(aliases.count == entries.count)
        for (stored, entry) in zip(aliases, entries) {
            #expect(stored["characteristic"] == entry["characteristic"])
            #expect(stored["name"] == entry["name"])
            #expect(stored["kind"] == entry["kind"])
            #expect(stored["treat_as"] == entry["treat_as"])
            #expect(stored["writable"] == false)
            #expect(stored["used_by_enabled_flows"] == [])
        }
        // Saving the same entry again changes nothing.
        let same = try await harness.call("create_or_update_capability_alias", ["alias": entries[0]])
        #expect(same.structured["changed"] == false)
    }

    @Test("writable: true in the input is ignored; the alias is stored Writable off")
    func writableIgnored() async throws {
        let harness = try await started()
        let answer = try await harness.call("create_or_update_capability_alias", ["alias": Self.alias(writable: true)])
        #expect(!answer.isError, "\(answer.text)")
        let stored = try await harness.runtime.capabilityAliases()
        #expect(stored.map(\.alias.writable) == [false])
    }

    @Test("a malformed entry, a bad UUID or a name another alias has is isError and stores nothing")
    func validation() async throws {
        let harness = try await started()
        let badUUID = try await harness.call("create_or_update_capability_alias", ["alias": Self.alias("nope")])
        #expect(badUUID.isError)
        #expect(badUUID.text.contains("alias"))
        var extra = try #require(Self.alias().objectValue)
        extra["device_id"] = .string(Self.plugID)
        let unknownKey = try await harness.call("create_or_update_capability_alias", ["alias": .object(extra)])
        #expect(unknownKey.isError)
        #expect(try await harness.runtime.capabilityAliases().isEmpty)

        #expect(try await !harness.call("create_or_update_capability_alias", ["alias": Self.alias()]).isError)
        let clash = try await harness.call(
            "create_or_update_capability_alias", ["alias": Self.alias(Self.total, name: "consumption")]
        )
        #expect(clash.isError)
        #expect(try await harness.runtime.capabilityAliases().count == 1)
    }

    // MARK: In use (ADR 0044 §6)

    @Test("an alias an enabled Flow names by slug is not changed; once the Flow is disabled it is")
    func inUseBySlug() async throws {
        let harness = try await started()
        #expect(try await !harness.call("create_or_update_capability_alias", ["alias": Self.alias()]).isError)
        var flow = try await Self.watcher(
            harness,
            slug: "watch_power",
            capability: "custom(\(Self.power.lowercased()))"
        )

        let listed = try await harness.call("list_capability_aliases").structured
        #expect(listed["aliases"]?[0]?["used_by_enabled_flows"]?[0]?["slug"] == "watch_power")

        let renamed = try await harness.call(
            "create_or_update_capability_alias", ["alias": Self.alias(name: "Power draw")]
        )
        #expect(renamed.isError)
        #expect(renamed.text.contains("Watch watch_power"))
        #expect(renamed.structured["used_by_enabled_flows"]?[0]?["slug"] == "watch_power")
        #expect(try await harness.runtime.capabilityAliases().first?.alias.name == "Consumption")
        // The same entry again is not a change, so it is not refused.
        #expect(try await harness.call("create_or_update_capability_alias", ["alias": Self.alias()])
            .structured["changed"] == false)

        flow.enabled = false
        try await harness.save(flow)
        let allowed = try await harness.call(
            "create_or_update_capability_alias", ["alias": Self.alias(name: "Power draw")]
        )
        #expect(!allowed.isError, "\(allowed.text)")
        #expect(allowed.structured["changed"] == true)
        #expect(try await harness.runtime.capabilityAliases().first?.alias.name == "Power draw")
    }

    @Test("a treated alias an enabled Flow uses through its standard slug on \"any\" device is not changed")
    func inUseThroughTreatAs() async throws {
        let harness = try await started()
        let treated = Self.alias(name: "Probe", unit: "°C", kind: ["number": [:]], treatAs: "temperature")
        let created = try await harness.call("create_or_update_capability_alias", ["alias": treated])
        #expect(!created.isError, "\(created.text)")
        try await Self.watcher(harness, slug: "warm", capability: "temperature", device: "any")
        let changed = try await harness.call("create_or_update_capability_alias", [
            "alias": Self.alias(name: "Probe", unit: "°C", kind: ["number": [:]], treatAs: .null),
        ])
        #expect(changed.isError)
        #expect(changed.text.contains("Watch warm"))
    }

    @Test("a Writable alias is changed only in the app")
    func writableRefused() async throws {
        let harness = try await started()
        try await harness.runtime.saveCapabilityAlias(CapabilityAlias(
            characteristic: Self.power, name: "Consumption", unit: "W", kind: .number(min: 0, max: nil, step: nil),
            treatAs: nil, writable: true, hidden: false
        ))
        let answer = try await harness.call(
            "create_or_update_capability_alias", ["alias": Self.alias(name: "Power draw")]
        )
        #expect(answer.isError)
        #expect(answer.text.contains("Writable"))
        let stored = try #require(try await harness.runtime.capabilityAliases().first?.alias)
        #expect(stored.name == "Consumption")
        #expect(stored.writable)
    }

    @Test("tools/list has no delete, enable, run or write tool")
    func noDeletes() async throws {
        let harness = try MCPRuntimeHarness()
        let result = try await harness.mcp.handle(method: "tools/list", params: nil).get()
        let names = result["tools"]?.arrayValue?.compactMap { $0["name"]?.stringValue } ?? []
        for word in ["delete", "remove", "enable", "run_flow", "set_device", "write"] {
            #expect(!names.contains { $0.contains(word) }, "\(word)")
        }
    }
}
