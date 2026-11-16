import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import Foundation
import Testing

/// `AppRuntime.importFlow(_:replacing:)` on SimulatedBackend + ManualClock + in-memory stores (ADR 0029 §1).
@Suite("AppRuntime import", .timeLimit(.minutes(1)))
struct AppRuntimeImportTests {
    typealias Harness = RuntimeHarness

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        return harness
    }

    /// An enabled Flow with a Device Event trigger, as `FlowImporter` would hand it over (but enabled, to prove the
    /// runtime disables it).
    private func incoming(_ slug: Slug = "evening") -> Flow {
        Harness.flow(slug, trigger: .deviceEvent, Harness.deviceTrigger())
    }

    @Test("a new import is saved disabled under a new id with fresh action ids")
    func newImport() async throws {
        let harness = try await started()
        let flow = incoming()
        let saved = try await harness.runtime.importFlow(flow, replacing: nil)
        #expect(saved.id != flow.id)
        #expect(saved.slug == "evening")
        #expect(!saved.enabled)
        #expect(saved.version == 1)
        #expect(saved.actions.map(\.slug) == flow.actions.map(\.slug))
        #expect(Set(saved.actions.map(\.id)).isDisjoint(with: flow.actions.map(\.id)))
        let stored = try #require(try await harness.runtime.flowRepository?.flow(id: saved.id))
        #expect(stored == saved)
        let status = await harness.runtime.status
        #expect(status.flowCount == 1)
        #expect(status.enabledFlowCount == 0)
        #expect(status.registeredTriggers.isEmpty)
        await harness.runtime.stop()
    }

    @Test("Replace keeps the id, bumps the version, takes the new graph and unregisters the old triggers")
    func replaceKeepsID() async throws {
        let harness = try await started()
        let existing = try await harness.save(incoming())
        #expect(await harness.runtime.status.registeredTriggers == ["device_event": 1])
        var flow = incoming()
        flow.name = "Evening v2"
        flow.actions.append(Action(slug: "extra", type: .transform, name: "Extra", config: ["template": ["a": 1]]))
        let saved = try await harness.runtime.importFlow(flow, replacing: existing.id)
        #expect(saved.id == existing.id)
        #expect(saved.slug == existing.slug)
        #expect(saved.version == existing.version + 1)
        #expect(saved.name == "Evening v2")
        #expect(saved.actions.map(\.slug) == ["start", "echo", "extra"])
        #expect(!saved.enabled)
        #expect(saved.createdAt == existing.createdAt)
        let all = try #require(try await harness.runtime.flowRepository?.allFlows())
        #expect(all.map(\.id) == [existing.id])
        let status = await harness.runtime.status
        #expect(status.registeredTriggers.isEmpty)
        #expect(status.enabledFlowCount == 0)
        await harness.runtime.stop()
    }

    @Test("Import as copy gets a new id and a _2 slug next to the existing Flow")
    func copyGetsUniqueSlug() async throws {
        let harness = try await started()
        let existing = try await harness.save(incoming())
        let copy = try await harness.runtime.importFlow(incoming(), replacing: nil)
        let again = try await harness.runtime.importFlow(incoming(), replacing: nil)
        #expect(copy.id != existing.id)
        #expect(copy.slug == "evening_2")
        #expect(again.slug == "evening_3")
        #expect(!copy.enabled)
        let stillThere = try #require(try await harness.runtime.flowRepository?.flow(id: existing.id))
        #expect(stillThere.enabled)
        let status = await harness.runtime.status
        #expect(status.flowCount == 3)
        #expect(status.registeredTriggers == ["device_event": 1])
        await harness.runtime.stop()
    }

    @Test("Replace keeps its slug unless another Flow took it")
    func replaceSlugCollision() async throws {
        let harness = try await started()
        let target = try await harness.save(incoming("morning"))
        try await harness.save(incoming("evening"))
        let saved = try await harness.runtime.importFlow(incoming("evening"), replacing: target.id)
        #expect(saved.id == target.id)
        #expect(saved.slug == "evening_2")
        await harness.runtime.stop()
    }

    @Test("an imported document round-trips through FlowImporter and stays disabled")
    func fromDocument() async throws {
        let harness = try await started()
        let document = try FlowFormat.decode(Data(contentsOf: Harness.fixture("sample-flow.flow.json")))
        let flow = try FlowImporter.flow(from: document)
        let saved = try await harness.runtime.importFlow(flow, replacing: nil)
        #expect(saved.slug == document.flow.slug)
        #expect(!saved.enabled)
        #expect(await harness.runtime.status.registeredTriggers.isEmpty)
        await harness.runtime.stop()
    }

    // MARK: - Backup capability aliases (ADR 0037 §6)

    static let consumption = "E863F10D-079E-48FF-8F27-9C2605A29F52"
    static let total = "E863F10C-079E-48FF-8F27-9C2605A29F52"

    /// A backup as JSON at `version`, with a `capability_aliases` section only when `aliases` is true.
    static func backupJSON(version: Int, aliases: Bool) -> String {
        let section = aliases ? """
        , "capability_aliases": [
          { "characteristic": "\(consumption)", "name": "Consumption", "unit": "W",
            "kind": { "number": { "min": 0 } }, "treat_as": null, "writable": true, "hidden": false },
          { "characteristic": "\(total)", "name": "Display mode",
            "kind": { "list": { "2": "Off", "0": "Auto", "10": "Dim" } }, "treat_as": null, "writable": false,
            "hidden": true }
        ]
        """ : ""
        return """
        { "format": "sereno.backup", "format_version": \(version), "exported_at": "2026-09-30T12:00:00.000Z",
          "app_version": "0.2.0", "flows": [], "settings": {}, "credentials": [], "tables": []\(section) }
        """
    }

    @Test("a v3 backup restores its capability aliases with Writable off, lists in display order")
    func restoreV3Aliases() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(CapabilityAlias(
            characteristic: Self.consumption, name: "Mine", kind: .toggle, writable: true
        ))
        let backup = try BackupDocument.decode(Data(Self.backupJSON(version: 3, aliases: true).utf8))
        #expect(try await runtime.restoreCapabilityAliases(from: backup) == 2)
        let listed = try await runtime.capabilityAliases()
        #expect(listed.map(\.alias.name) == ["Consumption", "Display mode"])
        #expect(listed.allSatisfy { !$0.alias.writable })
        #expect(listed.last?.alias.kind == .list([
            .init(raw: "0", label: "Auto"), .init(raw: "2", label: "Off"), .init(raw: "10", label: "Dim"),
        ]))
        #expect(listed.last?.alias.hidden == true)
        let hub = try #require(await runtime.deviceHub)
        #expect(await hub.capabilityAliases.count == 2)
        await runtime.stop()
    }

    @Test("a v2 backup has no capability aliases and leaves the table as it is")
    func restoreV2LeavesAliases() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(CapabilityAlias(
            characteristic: Self.consumption, name: "Mine", kind: .toggle, writable: true
        ))
        let backup = try BackupDocument.decode(Data(Self.backupJSON(version: 2, aliases: false).utf8))
        #expect(backup.capabilityAliases.isEmpty)
        #expect(try await runtime.restoreCapabilityAliases(from: backup) == nil)
        let listed = try await runtime.capabilityAliases()
        #expect(listed.map(\.alias.name) == ["Mine"])
        #expect(listed.first?.alias.writable == true)
        await runtime.stop()
    }

    @Test("a stopped runtime throws notRunning; an unknown replace target throws flowNotFound")
    func errors() async throws {
        let harness = try Harness()
        await #expect(throws: AppRuntimeError.notRunning) {
            try await harness.runtime.importFlow(incoming(), replacing: nil)
        }
        try await harness.start()
        let missing = FlowID()
        await #expect(throws: AppRuntimeError.flowNotFound(missing)) {
            try await harness.runtime.importFlow(incoming(), replacing: missing)
        }
        #expect(try await harness.runtime.flowRepository?.allFlows().isEmpty == true)
        await harness.runtime.stop()
    }
}
