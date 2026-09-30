import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("FlowRepository")
struct FlowRepositoryTests {
    private func makeRepository() throws -> FlowRepository {
        try FlowRepository(database: AppDatabase.inMemory())
    }

    @Test("the sample Flow round-trips through flows, actions and edges (PRD §9.1)")
    func sampleRoundTrip() async throws {
        let repository = try makeRepository()
        let sample = SampleFlow.eveningMotionLights
        let saved = try await repository.save(sample, at: instant())
        #expect(saved.version == sample.version, "a first save keeps the Flow's own version")
        #expect(saved.createdAt == instant())
        #expect(saved.updatedAt == instant())

        let loaded = try #require(try await repository.flow(id: sample.id))
        #expect(loaded == saved)
        #expect(loaded.actions == sample.actions, "actions come back in declaration order, ids intact")
        #expect(loaded.edges == sample.edges)
        #expect(loaded.returnAction == "store_reading")
        #expect(loaded.tags == ["living-room", "lights"])
        #expect(try await repository.flow(slug: "evening_motion_lights") == saved)
        #expect(try await repository.flow(slug: "missing") == nil)
    }

    @Test("every save bumps the stored version by one and keeps created_at (PRD §6)")
    func versionBump() async throws {
        let repository = try makeRepository()
        let first = try await repository.save(Flow(slug: "porch", name: "Porch"), at: instant())
        #expect(first.version == 1)
        var edited = first
        edited.name = "Porch light"
        let second = try await repository.save(edited, at: instant(60))
        #expect(second.version == 2)
        #expect(second.createdAt == instant())
        #expect(second.updatedAt == instant(60))

        var stale = first
        stale.version = 1
        let third = try await repository.save(stale, at: instant(120))
        #expect(third.version == 3, "the stored version wins over a stale value")
        #expect(try await repository.flow(id: first.id)?.version == 3)
    }

    @Test("flow_versions keeps the newest 50 snapshots per Flow (PRD §9.1)")
    func snapshotCap() async throws {
        let repository = try makeRepository()
        var flow = Flow(slug: "porch", name: "Porch")
        var saves: [Flow] = []
        for index in 0 ..< 55 {
            flow.description = "edit \(index)"
            flow = try await repository.save(flow, at: instant(Double(index)))
            saves.append(flow)
        }
        let other = try await repository.save(Flow(slug: "garage", name: "Garage"), at: instant())

        let versions = try await repository.versions(of: flow.id)
        #expect(versions.count == FlowRepository.keptVersions)
        #expect(versions.first?.version == 55)
        #expect(versions.last?.version == 6)
        #expect(versions.first?.savedDate == instant(54))
        #expect(try await repository.flow(id: flow.id, atVersion: 5) == nil, "pruned")
        #expect(try await repository.flow(id: flow.id, atVersion: 10) == saves[9])
        #expect(try await repository.versions(of: other.id).count == 1, "other Flows' history is untouched")
    }

    @Test("a re-slug keeps ActionIDs and rewrites edges (PRD §9.1, D-12)")
    func reslugKeepsIDs() async throws {
        let repository = try makeRepository()
        let saved = try await repository.save(SampleFlow.eveningMotionLights, at: instant())
        let renamed = saved.renamingAction("lamp_on", to: "lamp_bright")
        let resaved = try await repository.save(renamed, at: instant(1))
        let loaded = try #require(try await repository.flow(id: saved.id))
        #expect(loaded == resaved)
        #expect(loaded.action("lamp_bright")?.id == SampleFlow.actionID(3))
        #expect(loaded.edges.contains(Edge(from: "after_sunset", port: .true, to: "lamp_bright")))
    }

    @Test("two actions can swap slugs in one save")
    func swapSlugs() async throws {
        let repository = try makeRepository()
        let first = Action(slug: "first", type: .schedule, name: "First")
        let second = Action(slug: "second", type: .notify, name: "Second")
        let flow = try await repository.save(
            Flow(slug: "swap", name: "Swap", actions: [first, second], edges: [Edge(from: "first", to: "second")]),
            at: instant()
        )
        var swapped = flow
        swapped.actions[0].slug = "second"
        swapped.actions[1].slug = "first"
        swapped.edges = [Edge(from: "second", to: "first")]
        let saved = try await repository.save(swapped, at: instant(1))
        #expect(try await repository.flow(id: flow.id) == saved)
    }

    @Test("an edge to an unknown action fails the save and rolls it back")
    func unknownEdgeEndpoint() async throws {
        let repository = try makeRepository()
        let flow = Flow(
            slug: "broken",
            name: "Broken",
            actions: [Action(slug: "start", type: .schedule, name: "Start")],
            edges: [Edge(from: "start", to: "ghost")]
        )
        await #expect(throws: FlowStoreError.edgeEndpointNotFound("ghost")) {
            try await repository.save(flow, at: instant())
        }
        #expect(try await repository.flow(id: flow.id) == nil)
        #expect(try await repository.allFlows().isEmpty)
    }

    @Test("allFlows is ordered by name, and delete cascades to every child row (PRD §9.1)")
    func listAndDelete() async throws {
        let repository = try makeRepository()
        let sample = try await repository.save(SampleFlow.eveningMotionLights, at: instant())
        let alpha = try await repository.save(Flow(slug: "alpha", name: "alpha"), at: instant())
        #expect(try await repository.allFlows().map(\.slug) == ["alpha", "evening_motion_lights"])

        #expect(try await repository.delete(id: sample.id))
        #expect(try await repository.delete(id: sample.id) == false)
        #expect(try await repository.allFlows() == [alpha])
        let counts = try await repository.database.read { db in
            try ["actions", "edges", "flow_versions"].map { table in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table) WHERE flow_id = ?", arguments: [
                    sample.id.description,
                ]) ?? -1
            }
        }
        #expect(counts == [0, 0, 0])
    }

    @Test("a snapshot is the Flow's JSON with ISO-8601 timestamps")
    func snapshotShape() async throws {
        let repository = try makeRepository()
        let saved = try await repository.save(SampleFlow.eveningMotionLights, at: instant(0.25))
        let snapshot = try #require(try await repository.versions(of: saved.id).first?.snapshot)
        #expect(snapshot["slug"] == "evening_motion_lights")
        #expect(snapshot["updated_at"] == "2026-09-30T00:00:00.250Z")
        #expect(snapshot["actions"]?.arrayValue?.count == 10)
        #expect(try FlowSnapshot.decode(snapshot) == saved)
    }
}
