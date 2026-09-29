import FlowEngine
import Testing

@Suite("FlowGraph")
struct FlowGraphTests {
    private let flow = SampleFlow.eveningMotionLights

    @Test("Lookup, triggers and direct neighbours")
    func neighbours() throws {
        let graph = flow.graph
        #expect(graph.action("lamp_on")?.name == "Lamp on")
        #expect(graph.action("nope") == nil)
        #expect(graph.triggers.map(\.slug) == ["motion_detected"])
        #expect(graph.successors(of: "after_sunset") == ["lamp_on", "fetch_weather"])
        #expect(graph.successors(of: "lamp_on") == ["notify_arrival", "wait_10m"])
        #expect(graph.successors(of: "log_to_sheet").isEmpty)
        #expect(graph.predecessors(of: "after_sunset") == ["motion_detected"])
        #expect(graph.predecessors(of: "motion_detected").isEmpty)
        #expect(graph.outgoingEdges(from: "after_sunset").map(\.port) == [.true, .true])
        #expect(graph.incomingEdges(to: "lamp_off") == [Edge(from: "wait_10m", port: .default, to: "lamp_off")])
    }

    @Test("ancestors(of:) is the template-addressable set — siblings excluded (PRD §6.1)")
    func ancestors() {
        let graph = flow.graph
        #expect(graph.ancestors(of: "notify_arrival") == ["lamp_on", "after_sunset", "motion_detected"])
        #expect(!graph.ancestors(of: "notify_arrival").contains("fetch_weather"))
        #expect(graph.ancestors(of: "motion_detected").isEmpty)
        #expect(graph.ancestors(of: "store_reading")
            == ["build_reading", "fetch_weather", "after_sunset", "motion_detected"])
        #expect(graph.isUpstream("motion_detected", of: "log_to_sheet"))
        #expect(!graph.isUpstream("fetch_weather", of: "notify_arrival"))
        #expect(!graph.isUpstream("notify_arrival", of: "notify_arrival"))
    }

    @Test("descendants(of:) walks every downstream path")
    func descendants() {
        let graph = flow.graph
        #expect(graph.descendants(of: "lamp_on") == ["notify_arrival", "wait_10m", "lamp_off"])
        #expect(graph.descendants(of: "log_to_sheet").isEmpty)
        #expect(graph.descendants(of: "motion_detected").count == 9)
    }

    @Test("Every action is reachable from the trigger")
    func reachability() {
        let graph = flow.graph
        for action in flow.actions {
            #expect(graph.isReachableFromTrigger(action.slug), "\(action.slug)")
        }
        var orphaned = flow
        orphaned.actions.append(Action(slug: "stray", type: .notify, name: "Stray"))
        #expect(!orphaned.graph.isReachableFromTrigger("stray"))
    }

    @Test("topologicalOrder is Kahn's, tie-broken by y then x then slug")
    func topologicalOrder() {
        let order = flow.graph.topologicalOrder()
        #expect(order.count == 10)
        #expect(order.first == "motion_detected")
        #expect(order.dropFirst().first == "after_sunset")
        #expect(order == [
            "motion_detected", "after_sunset", "lamp_on", "fetch_weather",
            "notify_arrival", "wait_10m", "build_reading", "lamp_off",
            "store_reading", "log_to_sheet",
        ])
        for edge in flow.edges {
            let source = order.firstIndex(of: edge.from) ?? -1
            let target = order.firstIndex(of: edge.to) ?? -1
            #expect(source < target, "\(edge.from) → \(edge.to)")
        }
    }

    @Test("Actions stranded inside a cycle still appear in the graph order")
    func topologicalOrderWithCycle() {
        let looped = flow.addingEdge(Edge(from: "lamp_off", port: .default, to: "lamp_on"))
        let order = looped.graph.topologicalOrder()
        #expect(order.count == 10)
        #expect(Set(order) == Set(looped.actions.map(\.slug)))
        #expect(order.first == "motion_detected")
    }

    @Test("cycles() is empty for the sample and finds the loop once a back edge exists")
    func cycles() {
        #expect(flow.graph.cycles().isEmpty)
        let looped = flow.addingEdge(Edge(from: "lamp_off", port: .default, to: "lamp_on"))
        let found = looped.graph.cycles()
        #expect(found.count == 1)
        #expect(Set(found.first ?? []) == ["lamp_on", "wait_10m", "lamp_off"])
        let selfLooped = flow.addingEdge(Edge(from: "lamp_off", port: .default, to: "lamp_off"))
        #expect(selfLooped.graph.cycles() == [["lamp_off"]])
    }

    @Test("An empty Flow answers every query without blowing up")
    func emptyFlow() {
        let empty = Flow(slug: "empty", name: "Empty")
        let graph = empty.graph
        #expect(graph.slugs.isEmpty)
        #expect(graph.triggers.isEmpty)
        #expect(graph.topologicalOrder().isEmpty)
        #expect(graph.cycles().isEmpty)
        #expect(graph.ancestors(of: "nope").isEmpty)
        #expect(!graph.isReachableFromTrigger("nope"))
    }
}
