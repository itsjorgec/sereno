import DeviceKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// ADR 0041 QA round 3: a Flow duplicated to another home never shares its source's generated Webhook secret, even
/// when both were saved at the same instant (the owner tie-break by id would favour the copy) and after the source is
/// deleted.
@Suite("AppRuntime homes, QA round 3 (ADR 0041)")
struct HomesQARound3Tests {
    typealias Harness = RuntimeHarness

    static let homeA = HomesRuntimeTests.homeA
    static let beach = HomesRuntimeTests.beach
    static let plain = "webhook.doorbell.start"
    /// The source sorts after the copy by id, so a tie on `createdAt` alone would hand the copy the plain name.
    static let sourceID = FlowID(uuid: UUID(uuid: (
        0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x4F, 0xFF, 0xBF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF
    )))
    static let copyID = FlowID(uuid: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1)))

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        try await harness.waitUntil("homes cached") {
            await harness.runtime.status.homes.count == 2
        }
        return harness
    }

    private func credential(of flow: Flow, _ harness: Harness) async throws -> String? {
        let webhook = try #require(await harness.runtime.system?.webhook)
        return await webhook.registrations.first { $0.flowID == flow.id }?.credentialName
    }

    private func doorbell(_ id: FlowID, _ home: HomeID, path: String, enabled: Bool) -> Flow {
        var flow = Harness.flow("doorbell", trigger: .webhook, ["path": .string(path)])
        flow.id = id
        flow.homeID = home
        flow.enabled = enabled
        return flow
    }

    @Test("an enabled source owns its plain name; a copy saved at the same instant is scoped, before and after delete")
    func copyAtSameInstantOfEnabledSource() async throws {
        let harness = try await started()
        let source = try await harness.save(doorbell(Self.sourceID, Self.homeA, path: "ring", enabled: true))
        #expect(try await credential(of: source, harness) == Self.plain)
        let sourceSecret = try #require(await harness.secrets.secret(named: Self.plain))

        let copy = try await harness.save(doorbell(Self.copyID, Self.beach, path: "ring-beach", enabled: true))
        #expect(copy.createdAt == source.createdAt, "the tie this test is about")
        let scoped = try #require(await credential(of: copy, harness))
        #expect(scoped != Self.plain)
        #expect(await harness.secrets.secret(named: scoped) != sourceSecret)

        try await harness.runtime.deleteFlow(id: source.id)
        await harness.runtime.refreshHomes()
        await harness.runtime.apply(flow: copy)
        #expect(try await credential(of: copy, harness) == scoped)
        await harness.runtime.stop()
    }

    @Test("a disabled source's plain secret (made before homes) is claimed at the home sync; its copy never gets it")
    func copyOfDisabledLegacySource() async throws {
        let harness = try await started()
        await harness.secrets.setSecret("source-secret", named: Self.plain)
        let source = try await harness.save(doorbell(Self.sourceID, Self.homeA, path: "ring", enabled: false))
        await harness.runtime.refreshHomes()
        // Duplicate to home: a disabled copy at the same instant, then the source is deleted, then the copy is
        // switched on.
        var copy = try await harness.save(doorbell(Self.copyID, Self.beach, path: "ring-beach", enabled: false))
        #expect(copy.createdAt == source.createdAt)
        try await harness.runtime.deleteFlow(id: source.id)
        await harness.runtime.refreshHomes()
        copy = try await harness.runtime.setEnabled(flowID: copy.id, enabled: true)
        let name = try #require(await credential(of: copy, harness))
        #expect(name == Self.plain + "." + AppRuntime.homeKey(Self.beach))
        #expect(await harness.secrets.secret(named: name) != "source-secret")
        await harness.runtime.stop()
    }
}
