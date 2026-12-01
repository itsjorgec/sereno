// MCPHomesToolsTests — the optional `home` argument of the MCP tools (ADR 0041 §8) over the fixture's two invented
// homes: Home A (primary, selected by default) and Beach House (shared). A selector, not a capability: the ADR 0039
// write limits are unchanged.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("MCP tools: homes (ADR 0041 §8)", .timeLimit(.minutes(1)))
struct MCPHomesToolsTests {
    typealias Harness = MCPRuntimeHarness

    private func started() async throws -> MCPRuntimeHarness {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        return harness
    }

    static let homeAJSON: JSONValue = ["id": .string(Harness.homeA), "name": "Home A"]
    static let beachJSON: JSONValue = ["id": .string(Harness.beachHouse), "name": "Beach House"]

    static func tick(_ slug: Slug, home: String) -> Flow {
        Flow(slug: slug, name: "Tick \(home.prefix(2))", enabled: false, actions: [
            Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "cron", "expression": "0 7 * * *"]),
        ], homeID: HomeID(home))
    }

    /// A Webhook-triggered document on `path`.
    static func webhookDocument(slug: String, path: String) -> JSONValue {
        [
            "format": "sereno.flow", "format_version": 1,
            "flow": ["slug": .string(slug), "name": "Hook"],
            "actions": [
                [
                    "slug": "hook", "type": "webhook", "name": "Hook", "config": ["path": .string(path)],
                    "position": ["x": 0, "y": 0],
                ],
                [
                    "slug": "say", "type": "notify", "name": "Say", "config": ["title": "{{ flow.home }}"],
                    "position": ["x": 240, "y": 0],
                ],
            ],
            "edges": [["from": "hook", "to": "say"]],
        ]
    }

    // MARK: Resolving the home

    @Test("list_devices: the selected home by default, another by name or id, each device with its home")
    func devicesPerHome() async throws {
        let harness = try await started()
        let byName = try await harness.call("list_devices", ["home": "Beach House"]).structured
        #expect(byName["count"] == 2)
        #expect(byName["home"] == Self.beachJSON)
        #expect(byName["devices"]?.arrayValue?.allSatisfy { $0["home"] == Self.beachJSON } == true)
        let byID = try await harness.call("list_devices", ["home": .string(Harness.beachHouse)]).structured
        #expect(byID == byName)
        try await harness.runtime.selectHome(HomeID(Harness.beachHouse))
        #expect(try await harness.call("list_devices").structured == byName)
    }

    @Test("an unknown home lists the homes; an ambiguous name lists the candidates' ids and names")
    func unknownAndAmbiguousHomes() async throws {
        let harness = try await started()
        let unknown = try await harness.call("list_devices", ["home": "Cabin"])
        #expect(unknown.isError)
        #expect(unknown.text.contains("Beach House") && unknown.text.contains("Home A"))
        #expect(unknown.structured["homes"]?.arrayValue?.count == 2)
        let database = try #require(await harness.runtime.database)
        let twin = HomeID("0C000000-0000-4000-8000-00000000000C")
        try await HomeRepository(database: database).upsert([HomeUpsert(id: twin, name: "Home A")])
        let ambiguous = try await harness.call("list_flows", ["home": "Home A"])
        #expect(ambiguous.isError)
        let candidates = try #require(ambiguous.structured["candidates"]?.arrayValue)
        #expect(Set(candidates.compactMap { $0["id"]?.stringValue }) == [Harness.homeA, twin.rawValue])
        #expect(try await !harness.call("list_flows", ["home": .string(Harness.homeA)]).isError)
    }

    // MARK: Flows

    @Test("list_flows and get_flow: the same slug in two homes stays two Flows, each with its home")
    func flowsPerHome() async throws {
        let harness = try await started()
        let mine = try await harness.save(Self.tick("tick_daily", home: Harness.homeA))
        let beach = try await harness.save(Self.tick("tick_daily", home: Harness.beachHouse))
        let listed = try await harness.call("list_flows").structured
        #expect(listed["flows"]?.arrayValue?.map { $0["id"] } == [.string(mine.id.description)])
        #expect(listed["flows"]?[0]?["home"] == Self.homeAJSON)
        let beachListed = try await harness.call("list_flows", ["home": "Beach House"]).structured
        #expect(beachListed["flows"]?.arrayValue?.map { $0["id"] } == [.string(beach.id.description)])

        let got = try await harness.call("get_flow", ["slug": "tick_daily", "home": "Beach House"]).structured
        #expect(got["home"] == Self.beachJSON)
        #expect(try await harness.call("get_flow", ["slug": "tick_daily"]).structured["home"] == Self.homeAJSON)
        // An id finds the Flow wherever it is, unless a home that is not its own is named.
        #expect(try await harness.call("get_flow", ["id": .string(beach.id.description)]).structured["home"]
            == Self.beachJSON)
        #expect(try await harness.call("get_flow", ["id": .string(beach.id.description), "home": "Home A"]).isError)
    }

    @Test("create_or_update_flow: saves into the named home; the same slug may exist in the other")
    func createInHome() async throws {
        let harness = try await started()
        let mine = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": ["lamp": .string(Harness.lampID)],
        ])
        #expect(!mine.isError, "\(mine.text)")
        #expect(mine.structured["home"] == Self.homeAJSON)
        let beach = try await harness.call("create_or_update_flow", [
            "document": lampDocument(), "device_map": ["lamp": .string(Harness.beachLampID)], "home": "Beach House",
        ])
        #expect(!beach.isError, "\(beach.text)")
        #expect(beach.structured["home"] == Self.beachJSON)
        #expect(beach.structured["slug"] == "evening_lamp")
        #expect(beach.structured["enabled"] == false)
        let flows = try #require(await harness.runtime.flowRepository)
        let stored = try #require(try await flows.flow(slug: "evening_lamp", in: HomeID(Harness.beachHouse)))
        #expect(stored.homeID == HomeID(Harness.beachHouse))
        #expect(!stored.enabled)
        // replace_slug is resolved in the home too.
        let replaced = try await harness.call("create_or_update_flow", [
            "document": lampDocument(name: "Evening lamp 2"), "device_map": ["lamp": .string(Harness.beachLampID)],
            "replace_slug": "evening_lamp", "home": "Beach House",
        ])
        #expect(!replaced.isError, "\(replaced.text)")
        #expect(replaced.structured["id"] == .string(stored.id.description))
    }

    @Test("create_or_update_flow refuses a device of another home; validate_flow reports it as an error")
    func refusesDeviceInOtherHome() async throws {
        let harness = try await started()
        let arguments: JSONValue = [
            "document": lampDocument(), "device_map": ["lamp": .string(Harness.lampID)], "home": "Beach House",
        ]
        let refused = try await harness.call("create_or_update_flow", arguments)
        #expect(refused.isError)
        #expect(refused.text.contains("device_in_other_home"))
        #expect(try await #require(await harness.runtime.flowRepository).allFlows().isEmpty)
        let checked = try await harness.call("validate_flow", arguments).structured
        #expect(checked["ok"] == false)
        #expect(checked["issues"]?.arrayValue?.contains {
            $0["severity"] == "error" && $0["message"]?.stringValue?.hasPrefix("device_in_other_home") == true
        } == true)
        #expect(try await harness.call("validate_flow", [
            "document": lampDocument(), "device_map": ["lamp": .string(Harness.lampID)],
        ]).structured["ok"] == true)
    }

    @Test("create_or_update_flow refuses a webhook path another home's Flow uses")
    func refusesWebhookPathTaken() async throws {
        let harness = try await started()
        let first = try await harness.call("create_or_update_flow", [
            "document": Self.webhookDocument(slug: "door_hook", path: "door"), "device_map": [:],
        ])
        #expect(!first.isError, "\(first.text)")
        let clash = try await harness.call("create_or_update_flow", [
            "document": Self.webhookDocument(slug: "door_hook", path: "door"), "device_map": [:],
            "home": "Beach House",
        ])
        #expect(clash.isError)
        #expect(clash.text.contains("webhook_path_taken"))
        let other = try await harness.call("create_or_update_flow", [
            "document": Self.webhookDocument(slug: "door_hook", path: "door-beach"), "device_map": [:],
            "home": "Beach House",
        ])
        #expect(!other.isError, "\(other.text)")
    }

    // MARK: Runs and status

    @Test("list_runs: only the home's Flows' runs, each with its home; a flow_slug resolves in the home")
    func runsPerHome() async throws {
        let harness = try await started()
        let mine = try await harness.save(Self.tick("tick_daily", home: Harness.homeA))
        let beach = try await harness.save(Self.tick("tick_daily", home: Harness.beachHouse))
        let mineRun = try await harness.runOnce(mine)
        await harness.clock.advance(by: 60)
        let beachRun = try await harness.runOnce(beach)
        let runs = try await harness.call("list_runs", ["flow_slug": "tick_daily"]).structured
        #expect(runs["runs"]?.arrayValue?.map { $0["id"] } == [.string(mineRun.id.description)])
        #expect(runs["runs"]?[0]?["home"] == Self.homeAJSON)
        let beachRuns = try await harness.call("list_runs", ["home": "Beach House"]).structured
        #expect(beachRuns["runs"]?.arrayValue?.map { $0["id"] } == [.string(beachRun.id.description)])
        #expect(beachRuns["has_more"] == false)
    }

    @Test("list_runs filters by home in the query: other homes' newer runs and same-instant runs never hide one")
    func runsPageAcrossHomes() async throws {
        let harness = try await started()
        let mine = try await harness.save(Self.tick("tick_daily", home: Harness.homeA))
        let beach = try await harness.save(Self.tick("tick_daily", home: Harness.beachHouse))
        let old = try await harness.runOnce(mine)
        // Same instant in both homes: a page boundary on started_at alone would drop one of them.
        let tied = try await harness.runOnce(mine)
        _ = try await harness.runOnce(beach)
        for _ in 0 ..< 3 {
            await harness.clock.advance(by: 60)
            _ = try await harness.runOnce(beach)
        }
        let one = try await harness.call("list_runs", ["home": .string(Harness.homeA), "limit": 1]).structured
        #expect(one["runs"]?.arrayValue?.count == 1)
        #expect(one["has_more"] == true)
        let all = try await harness.call("list_runs", ["home": .string(Harness.homeA), "limit": 10]).structured
        let ids = Set(all["runs"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? [])
        #expect(ids == [old.id.description, tied.id.description])
        #expect(all["has_more"] == false)
    }

    @Test("runtime_status lists the homes with their counts and the selection")
    func statusListsHomes() async throws {
        let harness = try await started()
        try await harness.save(Self.tick("tick_daily", home: Harness.beachHouse))
        let homes = try #require(try await harness.call("runtime_status").structured["homes"]?.arrayValue)
        #expect(homes.map { $0["name"] } == ["Beach House", "Home A"])
        let beach = try #require(homes.first { $0["id"] == .string(Harness.beachHouse) })
        #expect(beach["selected"] == false)
        #expect(beach["shared"] == true)
        #expect(beach["devices"] == 2)
        #expect(beach["flows"] == 1)
        #expect(beach["enabled_flows"] == 0)
        let mine = try #require(homes.first { $0["id"] == .string(Harness.homeA) })
        #expect(mine["selected"] == true)
        #expect(mine["primary"] == true)
        #expect(mine["devices"] == 19)
    }
}
