// FlowDiffTests — the import conflict diff (PRD §10, ADR 0029 §1).
import FlowEngine
import FlowFormat
import Testing

@Suite("FlowDiff")
struct FlowDiffTests {
    private static func base() -> Flow {
        Flow(
            slug: "evening",
            name: "Evening",
            description: "Lights at dusk",
            tags: ["lights"],
            actions: [
                Action(slug: "start", type: .schedule, name: "Start", config: ["mode": "sunset"]),
                Action(slug: "lamp", type: .deviceAction, name: "Lamp", config: [
                    "device_id": "$device.lamp", "capability": "on_off", "value": true,
                ]),
                Action(slug: "tell", type: .notify, name: "Tell", config: ["title": "On"]),
            ],
            edges: [Edge(from: "start", to: "lamp"), Edge(from: "lamp", to: "tell")],
            returnAction: "tell"
        )
    }

    @Test("identical Flows with different ids and action ids diff to nothing")
    func identical() {
        let existing = Self.base()
        var incoming = Self.base()
        incoming.id = FlowID()
        incoming.version = 7
        incoming.enabled = false
        incoming.actions = incoming.actions.map { action in
            var fresh = action
            fresh.id = ActionID()
            return fresh
        }
        let diff = FlowDiff.between(existing: existing, incoming: incoming)
        #expect(diff.isEmpty)
        #expect(diff == FlowDiff())
    }

    @Test("actions added and removed are reported by slug in each Flow's order")
    func addedRemoved() {
        let existing = Self.base()
        var incoming = Self.base()
        incoming.actions.removeAll { $0.slug == "tell" }
        incoming.actions.append(Action(slug: "wait", type: .delay, name: "Wait"))
        incoming.actions.append(Action(slug: "log", type: .store, name: "Log"))
        let diff = FlowDiff.between(existing: existing, incoming: incoming)
        #expect(diff.actionsAdded == ["wait", "log"])
        #expect(diff.actionsRemoved == ["tell"])
        #expect(!diff.isEmpty)
    }

    @Test("changed actions list the sorted changed keys, config keys qualified")
    func changedKeys() {
        let existing = Self.base()
        var incoming = Self.base()
        incoming.actions[1].name = "Porch lamp"
        incoming.actions[1].position = Point(x: 10, y: 20)
        incoming.actions[1].notes = "new"
        incoming.actions[1].enabled = false
        incoming.actions[1].config["brightness"] = 80
        incoming.actions[0].config["mode"] = "sunrise"
        incoming.actions[2].type = .transform
        incoming.actions[2].config = [:]
        let diff = FlowDiff.between(existing: existing, incoming: incoming)
        #expect(diff.actionsChanged == [
            .init(slug: "start", changedKeys: ["config.mode"]),
            .init(slug: "lamp", changedKeys: ["config.brightness", "enabled", "name", "notes", "position"]),
            .init(slug: "tell", changedKeys: ["config.title", "type"]),
        ])
        #expect(diff.actionsAdded.isEmpty)
        #expect(diff.actionsRemoved.isEmpty)
    }

    @Test("edges added and removed")
    func edges() {
        let existing = Self.base()
        var incoming = Self.base()
        incoming.edges = [Edge(from: "start", to: "lamp"), Edge(from: "start", to: "tell")]
        let diff = FlowDiff.between(existing: existing, incoming: incoming)
        #expect(diff.edgesAdded == [Edge(from: "start", to: "tell")])
        #expect(diff.edgesRemoved == [Edge(from: "lamp", to: "tell")])
    }

    @Test("an edge whose port changed is one removal and one addition")
    func edgePort() {
        var existing = Self.base()
        existing.actions[1] = Action(slug: "lamp", type: .condition, name: "Gate")
        existing.edges[1] = Edge(from: "lamp", port: .true, to: "tell")
        var incoming = existing
        incoming.edges[1] = Edge(from: "lamp", port: .false, to: "tell")
        let diff = FlowDiff.between(existing: existing, incoming: incoming)
        #expect(diff.edgesAdded == [Edge(from: "lamp", port: .false, to: "tell")])
        #expect(diff.edgesRemoved == [Edge(from: "lamp", port: .true, to: "tell")])
    }

    @Test("header changes: name, description, tags, return action")
    func header() {
        let existing = Self.base()
        var incoming = Self.base()
        incoming.name = "Dusk"
        incoming.description = ""
        incoming.tags = ["lights", "evening"]
        incoming.returnAction = nil
        let diff = FlowDiff.between(existing: existing, incoming: incoming)
        #expect(diff.headerChanges == ["name", "description", "tags", "return_action"])
        #expect(diff.actionsChanged.isEmpty)
    }

    @Test("a diff of an imported document against its own export is empty")
    func roundTrip() throws {
        let existing = Self.base()
        let document = try FlowExporter.document(from: existing) { _ in nil }
        let incoming = try FlowImporter.flow(from: document)
        #expect(FlowDiff.between(existing: existing, incoming: incoming).isEmpty)
    }
}
