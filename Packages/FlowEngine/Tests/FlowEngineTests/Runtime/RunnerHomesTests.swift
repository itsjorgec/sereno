// RunnerHomesTests — the run context's home and Send to Flow inside one home (ADR 0041 §3, §5).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Runner: homes (ADR 0041)")
struct RunnerHomesTests {
    static let homeA = HomeID("home-a")
    static let beach = HomeID("beach-house")

    /// ``FakeEnvironment`` plus invented home names.
    struct HomesEnvironment: RunEnvironment {
        var names: [HomeID: String] = [RunnerHomesTests.homeA: "Home A", RunnerHomesTests.beach: "Beach House"]

        func environment(at now: Date) async -> JSONValue {
            await FakeEnvironment().environment(at: now)
        }

        func credentialNames() async -> [String] {
            []
        }

        func homeName(of id: HomeID) async -> String? {
            names[id]
        }
    }

    static func probe(_ slug: Slug, home: HomeID?) -> Flow {
        var flow = FlowBuilder.chain(slug, [FlowBuilder.transform("probe", [
            "home": "{{ flow.home }}",
            "home_id": "{{ flow.home_id }}",
        ])])
        flow.homeID = home
        return flow
    }

    @Test("flow.home is the home's name and flow.home_id its id")
    func homeInContext() async throws {
        let harness = RunnerHarness(environment: HomesEnvironment())
        let outcome = try await harness.run(Self.probe("lamp", home: Self.beach))
        #expect(await harness.output(outcome.run.id, "probe") == ["home": "Beach House", "home_id": "beach-house"])
    }

    @Test("both are null on a Flow with no home; the name is null when the environment does not know it")
    func homeNullWhenUnknown() async throws {
        let harness = RunnerHarness(environment: HomesEnvironment(names: [:]))
        let none = try await harness.run(Self.probe("lamp", home: nil))
        #expect(await harness.output(none.run.id, "probe") == ["home": .null, "home_id": .null])
        let unnamed = try await harness.run(Self.probe("lamp", home: Self.homeA))
        #expect(await harness.output(unnamed.run.id, "probe") == ["home": .null, "home_id": "home-a"])
    }

    /// `env.sunrise` per home: each home's own value, `nil` (no home) a third one.
    struct SolarEnvironment: RunEnvironment {
        func environment(at _: Date) async -> JSONValue {
            ["timezone": "UTC", "sunrise": "general", "sunset": "general"]
        }

        func environment(at _: Date, home: HomeID?) async -> JSONValue {
            let value: JSONValue = home.map { .string($0.rawValue) } ?? "general"
            return ["timezone": "UTC", "sunrise": value, "sunset": value]
        }

        func credentialNames() async -> [String] {
            []
        }
    }

    @Test("env.sunrise and env.sunset come from the Flow's home (ADR 0041 open question 1)")
    func envPerHome() async throws {
        let harness = RunnerHarness(environment: SolarEnvironment())
        func sunrise(_ home: HomeID?) async throws -> JSONValue? {
            var flow = FlowBuilder.chain("sun", [FlowBuilder.transform("probe", [
                "rise": "{{ env.sunrise }}", "set": "{{ env.sunset }}",
            ])])
            flow.homeID = home
            let outcome = try await harness.run(flow)
            return await harness.output(outcome.run.id, "probe")?["rise"]
        }
        #expect(try await sunrise(Self.beach) == "beach-house")
        #expect(try await sunrise(Self.homeA) == "home-a")
        #expect(try await sunrise(nil) == "general")
    }

    @Test("an environment written before homes gives every home the same env")
    func defaultEnvironmentPerHome() async {
        let plain = await FakeEnvironment().environment(at: Date())
        #expect(await FakeEnvironment().environment(at: Date(), home: Self.beach) == plain)
        #expect(await FakeEnvironment().environment(at: Date(), home: nil) == plain)
    }

    @Test("an environment written before homes renders flow.home as null")
    func defaultHomeName() async {
        #expect(await FakeEnvironment().homeName(of: Self.homeA) == nil)
    }

    @Test("Send to Flow resolves the target in the caller's home only")
    func sendToFlowStaysInHome() async throws {
        let harness = RunnerHarness()
        var target = FlowBuilder.chain("notify_all", [FlowBuilder.transform("mark", ["home": "beach"])])
        target.homeID = Self.beach
        await harness.flows.add(target)
        var callerA = FlowBuilder.chain("caller", [FlowBuilder.sendToFlow("call", target: "notify_all")])
        callerA.homeID = Self.homeA
        let refused = try await harness.run(callerA)
        #expect(refused.run.status == .failed)
        #expect(await harness.executions(refused.run.id, "call").last?.error?.code
            == ActionError.RunnerCode.flowNotFound)

        var callerBeach = callerA
        callerBeach.id = FlowID()
        callerBeach.homeID = Self.beach
        let called = try await harness.run(callerBeach)
        #expect(called.run.status == .succeeded)
        #expect(await harness.output(called.run.id, "call") == ["home": "beach"])
    }

    @Test("the in-memory provider looks a slug up per home; the default falls back to the one-slug lookup")
    func providerPerHome() async throws {
        var inA = Flow(slug: "notify_all", name: "Notify")
        inA.homeID = Self.homeA
        var beach = Flow(slug: "notify_all", name: "Notify")
        beach.homeID = Self.beach
        let loose = Flow(slug: "loose", name: "Loose")
        let provider = InMemoryFlowProvider([inA, beach, loose])
        #expect(try await provider.flow(slug: "notify_all", in: Self.homeA) == inA)
        #expect(try await provider.flow(slug: "notify_all", in: Self.beach) == beach)
        #expect(try await provider.flow(slug: "notify_all", in: nil) == nil)
        #expect(try await provider.flow(slug: "loose", in: nil) == loose)

        let legacy = SingleSlugProvider(flow: beach)
        #expect(try await legacy.flow(slug: "notify_all", in: Self.beach) == beach)
        #expect(try await legacy.flow(slug: "notify_all", in: Self.homeA) == nil)
        #expect(try await legacy.flow(slug: "other", in: Self.beach) == nil)
    }

    /// A provider that implements only the slug lookup of before ADR 0041.
    struct SingleSlugProvider: FlowProvider {
        let flow: Flow

        func flow(slug: Slug) async throws -> Flow? {
            slug == flow.slug ? flow : nil
        }

        func flow(id: FlowID) async throws -> Flow? {
            id == flow.id ? flow : nil
        }
    }
}
