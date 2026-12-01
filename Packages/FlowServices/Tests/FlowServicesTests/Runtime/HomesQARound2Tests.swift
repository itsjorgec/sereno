import DeviceKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// ADR 0041 QA round 2: the home sync under concurrency, Webhook secret ownership across homes and `env` per home.
@Suite("AppRuntime homes, QA round 2 (ADR 0041)")
struct HomesQARound2Tests {
    typealias Harness = RuntimeHarness

    static let homeA = HomesRuntimeTests.homeA
    static let beach = HomesRuntimeTests.beach

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        try await harness.waitUntil("homes cached") {
            await harness.runtime.status.homes.count == 2
        }
        return harness
    }

    /// The credential name the registered Webhook trigger of `flow` uses.
    private func credential(of flow: Flow, _ harness: Harness) async throws -> String? {
        let webhook = try #require(await harness.runtime.system?.webhook)
        return await webhook.registrations.first { $0.flowID == flow.id }?.credentialName
    }

    private func doorbell(_ home: HomeID, path: String, enabled: Bool = true) -> Flow {
        var flow = Harness.flow("doorbell", trigger: .webhook, ["path": .string(path)])
        flow.homeID = home
        flow.enabled = enabled
        return flow
    }

    @Test("two home syncs at once assign each Flow once and report no false slug clash")
    func concurrentSyncs() async throws {
        let harness = try await started()
        let flows = try #require(await harness.runtime.flowRepository)
        var ids: [FlowID] = []
        for index in 0 ..< 6 {
            let flow = try Harness.flow(
                #require(Slug(rawValue: "loose_\(index)")), trigger: .webhook, ["path": .string("p\(index)")]
            )
            try await ids.append(flows.save(flow, at: harness.clock.now).id)
        }
        async let first = harness.runtime.refreshHomes()
        async let second = harness.runtime.refreshHomes()
        async let third = harness.runtime.refreshHomes()
        let results = await [first, second, third].compactMap(\.self)
        #expect(results.count == 1, "the first pass assigns everything; the later ones find nothing to do")
        let noClash = results.allSatisfy(\.slugClashes.isEmpty)
        #expect(noClash)
        for id in ids {
            #expect(try await flows.flow(id: id)?.homeID == Self.homeA)
        }
        #expect(await harness.runtime.homeAssignmentNotice() == nil)
        await harness.runtime.stop()
    }

    @Test("a Beach House Flow never takes the plain secret a deleted Home A Flow made")
    func secretOwnerSurvivesDelete() async throws {
        let harness = try await started()
        let plain = "webhook.doorbell.start"
        let scoped = plain + "." + AppRuntime.homeKey(Self.beach)
        let first = try await harness.save(doorbell(Self.homeA, path: "ring"))
        #expect(try await credential(of: first, harness) == plain)
        let plainSecret = await harness.secrets.secret(named: plain)
        await harness.clock.advance(by: 1)
        let second = try await harness.save(doorbell(Self.beach, path: "ring-beach"))
        #expect(try await credential(of: second, harness) == scoped)

        try await harness.runtime.deleteFlow(id: first.id)
        await harness.runtime.apply(flow: second)
        #expect(try await credential(of: second, harness) == scoped, "the name stays with the Flow")

        // A new Beach House Flow with the slug, made after Home A's is gone, does not inherit Home A's secret.
        try await harness.runtime.deleteFlow(id: second.id)
        let third = try await harness.save(doorbell(Self.beach, path: "ring-again"))
        #expect(try await credential(of: third, harness) == scoped)
        let scopedSecret = await harness.secrets.secret(named: scoped)
        #expect(scopedSecret != plainSecret)

        // Home A keeps its plain name for a Flow made there again.
        let fourth = try await harness.save(doorbell(Self.homeA, path: "ring-a"))
        #expect(try await credential(of: fourth, harness) == plain)
        await harness.runtime.stop()
    }

    @Test("a plain secret made before homes stays with its Flow's home even while that Flow is off")
    func legacySecretClaimedWhileOff() async throws {
        let harness = try await started()
        let plain = "webhook.doorbell.start"
        await harness.secrets.setSecret("legacy-secret", named: plain)
        let legacy = try await harness.save(doorbell(Self.homeA, path: "ring", enabled: false))
        await harness.runtime.refreshHomes()
        await harness.clock.advance(by: 1)
        let beach = try await harness.save(doorbell(Self.beach, path: "ring-beach"))
        #expect(try await credential(of: beach, harness) == plain + "." + AppRuntime.homeKey(Self.beach))
        try await harness.runtime.deleteFlow(id: legacy.id)
        await harness.runtime.apply(flow: beach)
        #expect(try await credential(of: beach, harness) != plain)
        await harness.runtime.stop()
    }

    @Test("a trigger that names its own secret records no owner")
    func namedSecretUntouched() async throws {
        let harness = try await started()
        var flow = doorbell(Self.homeA, path: "ring")
        flow.actions[0].config["secret"] = "my_secret"
        await harness.secrets.setSecret("x", named: "my_secret")
        flow = try await harness.save(flow)
        #expect(try await credential(of: flow, harness) == "my_secret")
        let database = try #require(await harness.runtime.database)
        #expect(try await database.setting(AppRuntime.webhookSecretOwnerPrefix + "webhook.doorbell.start") == nil)
        await harness.runtime.stop()
    }

    @Test("env.sunrise and env.sunset follow the Flow's home location, else Settings › General")
    func envPerHome() async throws {
        let harness = try await started()
        try await harness.runtime.setLocation(latitude: 41.9, longitude: -87.6)
        try await harness.runtime.setHomeLocation(Self.beach, (latitude: -33.9, longitude: 151.2))
        let database = try #require(await harness.runtime.database)
        let environment = RuntimeEnvironment(
            location: SettingsLocationProvider(database: database), secrets: harness.secrets,
            homes: HomeRepository(database: database), timeZone: { TimeZone.gmt }
        )
        let now = Harness.t0
        let general = await environment.environment(at: now)
        #expect(general["sunrise"] != .null)
        #expect(await environment.environment(at: now, home: nil) == general)
        #expect(await environment.environment(at: now, home: Self.homeA) == general, "no own location")
        let beach = await environment.environment(at: now, home: Self.beach)
        #expect(beach["sunrise"] != .null)
        #expect(beach["sunrise"] != general["sunrise"])

        // The run context of a Beach House Flow carries Beach House's sunrise.
        var flow = Flow(slug: "sun", name: "Sun", enabled: false, actions: [
            Action(slug: "start", type: .webhook, name: "Start", config: ["path": "sun"]),
            Action(slug: "probe", type: .transform, name: "Probe", config: ["template": ["rise": "{{ env.sunrise }}"]]),
        ], edges: [Edge(from: "start", to: "probe")], returnAction: "probe")
        flow.homeID = Self.beach
        flow = try await harness.save(flow)
        let probe = try #require(flow.action("probe"))
        let result = await harness.runtime.testAction(flowID: flow.id, actionID: probe.id, input: [:])
        #expect(result.output?["rise"] != nil)
        #expect(result.output?["rise"] != general["sunrise"])
        await harness.runtime.stop()
    }
}
