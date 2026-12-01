// HomeAssignmentTests — the pure home assignment pass, one test per rule of ADR 0041 §10. Invented homes and ids.

import DeviceKit
import FlowEngine
@testable import FlowServices
import Testing

@Suite("Home assignment (ADR 0041 §10)")
struct HomeAssignmentTests {
    static let homeA = HomeInfo(id: HomeID("home-a"), name: "Home A", isPrimary: true)
    static let beach = HomeInfo(id: HomeID("home-b"), name: "Beach House")
    static let cabin = HomeInfo(id: HomeID("home-c"), name: "Alpine Cabin")
    static let homes = [homeA, beach]
    static let deviceHomes: [String: HomeID] = [
        "lamp-a": homeA.id, "motion-a": homeA.id, "lamp-b": beach.id, "motion-b": beach.id, "deck-b": beach.id,
        "lamp-c": cabin.id,
    ]

    static func device(_ slug: Slug, _ id: String) -> Action {
        Action(slug: slug, type: .deviceAction, name: slug.rawValue, config: ["device_id": .string(id)])
    }

    static func trigger(_ id: String) -> Action {
        Action(slug: "start", type: .deviceEvent, name: "Start", config: ["device_id": .string(id)])
    }

    static func call(_ target: String) -> Action {
        Action(slug: "call", type: .sendToFlow, name: "Call", config: ["target_flow": .string(target)])
    }

    static func flow(_ slug: Slug, _ actions: [Action], home: HomeID? = nil) -> Flow {
        Flow(slug: slug, name: slug.rawValue, actions: actions, homeID: home)
    }

    @Test("rule 1–2: devices all in one home give that home; unknown ids are ignored")
    func oneHome() {
        let flow = Self.flow("deck", [Self.trigger("deck-b"), Self.device("lamp", "lamp-b"), Self.device("x", "gone")])
        let plan = HomeAssignment.plan(flows: [flow], deviceHomes: Self.deviceHomes, homes: Self.homes)
        #expect(plan.assignments == [flow.id: Self.beach.id])
        #expect(plan.mixed.isEmpty)
        #expect(plan.narrowed.isEmpty)
    }

    @Test("rule 3: the home with the most devices wins and the Flow is mixed")
    func mostDevices() {
        let flow = Self.flow("mix", [
            Self.trigger("motion-a"), Self.device("one", "lamp-b"), Self.device("two", "deck-b"),
        ])
        let plan = HomeAssignment.plan(flows: [flow], deviceHomes: Self.deviceHomes, homes: Self.homes)
        #expect(plan.assignments[flow.id] == Self.beach.id)
        #expect(plan.mixed == [flow.id])
    }

    @Test("rule 3: a tie goes to the primary home, else to the first by name")
    func ties() {
        let tied = Self.flow("tie", [Self.trigger("lamp-a"), Self.device("b", "lamp-b")])
        let plan = HomeAssignment.plan(flows: [tied], deviceHomes: Self.deviceHomes, homes: Self.homes)
        #expect(plan.assignments[tied.id] == Self.homeA.id)
        let noPrimary = Self.flow("tie2", [Self.trigger("lamp-c"), Self.device("b", "lamp-b")])
        let three = HomeAssignment.plan(
            flows: [noPrimary], deviceHomes: Self.deviceHomes, homes: [Self.homeA, Self.beach, Self.cabin]
        )
        // Alpine Cabin sorts before Beach House.
        #expect(three.assignments[noPrimary.id] == Self.cabin.id)
    }

    @Test("rule 4: a device-less Flow follows callers that share one home, else the primary home")
    func deviceless() {
        let callee = Self.flow("notify_all", [
            Action(slug: "start", type: .webhook, name: "Start", config: ["path": "n"]),
        ])
        let caller = Self.flow("deck", [Self.trigger("deck-b"), Self.call("notify_all")])
        let chain = Self.flow("relay", [
            Action(slug: "start", type: .schedule, name: "Start", config: [:]), Self.call("deck_two"),
        ], home: Self.beach.id)
        let second = Self.flow("deck_two", [Self.call("leaf")])
        let leaf = Self.flow("leaf", [])
        let lonely = Self.flow("lonely", [Self.trigger("any")])
        let plan = HomeAssignment.plan(
            flows: [callee, caller, chain, second, leaf, lonely], deviceHomes: Self.deviceHomes, homes: Self.homes
        )
        #expect(plan.assignments[callee.id] == Self.beach.id)
        #expect(plan.assignments[second.id] == Self.beach.id)
        #expect(plan.assignments[leaf.id] == Self.beach.id)
        #expect(plan.assignments[lonely.id] == Self.homeA.id)
        #expect(plan.assignments[chain.id] == nil, "a Flow with a home keeps it")
        #expect(plan.narrowed == [lonely.id])
    }

    @Test("rule 4: callers in two homes send the callee to the primary home; rule 5 lists the other caller")
    func callersInTwoHomes() {
        let callee = Self.flow("notify_all", [])
        let fromA = Self.flow("hall", [Self.trigger("motion-a"), Self.call("notify_all")])
        let fromB = Self.flow("deck", [Self.trigger("deck-b"), Self.call("notify_all")])
        let plan = HomeAssignment.plan(flows: [callee, fromA, fromB], deviceHomes: Self.deviceHomes, homes: Self.homes)
        #expect(plan.assignments[callee.id] == Self.homeA.id)
        #expect(plan.crossHomeCalls == [fromB.id])
    }

    @Test("one home: nothing is narrowed; no homes: nothing is assigned")
    func singleAndNone() {
        let any = Self.flow("any", [Self.trigger("any")])
        let one = HomeAssignment.plan(flows: [any], deviceHomes: [:], homes: [Self.homeA])
        #expect(one.assignments == [any.id: Self.homeA.id])
        #expect(one.narrowed.isEmpty)
        #expect(!one.needsNotice)
        #expect(HomeAssignment.plan(flows: [any], deviceHomes: [:], homes: []).assignments.isEmpty)
    }

    @Test("the log line carries counts only")
    func logLine() {
        let flow = Self.flow(
            "mix",
            [Self.trigger("motion-a"), Self.device("one", "lamp-b"), Self.device("t", "deck-b")]
        )
        let plan = HomeAssignment.plan(flows: [flow], deviceHomes: Self.deviceHomes, homes: Self.homes)
        #expect(plan.logLine == "homes assigned flows=1 mixed=1 narrowed=0 cross_home_calls=0 slug_clashes=0")
        #expect(!plan.logLine.contains("Beach"))
    }
}
