import FlowEngine
@testable import FlowStore
import Foundation
import Testing

@Suite("CredentialRepository (ADR 0026 §5)")
struct CredentialRepositoryTests {
    @Test("upsert, fetch, list sorted and delete")
    func roundTrip() async throws {
        let repository = try CredentialRepository(database: AppDatabase.inMemory())
        try await repository.upsert(CredentialRecord(name: "zeta", keychainRef: Data([9]), createdAt: instant(1)))
        try await repository.upsert(CredentialRecord(
            name: "alpha",
            kind: .bearer,
            createdAt: instant(2),
            note: "weather"
        ))
        let alpha = try #require(await repository.credential(named: "alpha"))
        #expect(alpha.kind == .bearer)
        #expect(alpha.createdAt == instant(2))
        #expect(alpha.note == "weather")
        #expect(alpha.keychainRef == nil)
        #expect(try await repository.all().map(\.name) == ["alpha", "zeta"])

        try await repository.upsert(CredentialRecord(name: "zeta", keychainRef: Data([7]), kind: .basic))
        let zeta = try #require(await repository.credential(named: "zeta"))
        #expect(zeta.keychainRef == Data([7]))
        #expect(zeta.kind == .basic)
        #expect(zeta.createdAt == nil, "an upsert replaces the row")

        #expect(try await repository.delete(named: "alpha"))
        #expect(try await repository.delete(named: "alpha") == false)
        #expect(try await repository.credential(named: "alpha") == nil)
    }

    @Test("touchLastUsed, setKind and setNote update an existing row only")
    func metadataUpdates() async throws {
        let repository = try CredentialRepository(database: AppDatabase.inMemory())
        try await repository.upsert(CredentialRecord(name: "key"))
        try await repository.touchLastUsed(named: "key", at: instant(50))
        try await repository.setKind(.apiKey, named: "key")
        try await repository.setNote("prod", named: "key")
        var record = try #require(await repository.credential(named: "key"))
        #expect(record.lastUsedAt == instant(50))
        #expect(record.kind == .apiKey)
        #expect(record.note == "prod")
        try await repository.setNote(nil, named: "key")
        record = try #require(await repository.credential(named: "key"))
        #expect(record.note == nil)

        try await repository.touchLastUsed(named: "missing")
        #expect(try await repository.credential(named: "missing") == nil)
    }

    @Test("references(in:) finds both spellings, nested, and respects name boundaries")
    func references() async throws {
        let flow = try Flow(
            slug: #require(Slug(rawValue: "weather")),
            name: "Weather",
            actions: [
                action("fetch", config: [
                    "url": "https://x.test/?k={{ credentials.owm_key }}",
                    "headers": ["Authorization": "Bearer $credential:owm_key"],
                ]),
                action("nested", config: ["rows": [["v": "{{ credentials.owm_key | upcase }}"]]]),
                action("other", config: ["url": "{{ credentials.owm_key_2 }} $credential:owm_key2x"]),
                action("prefix", config: ["url": "{{ mycredentials.owm_key }}"]),
                action("plain", config: ["url": "https://x.test"]),
                Action(slug: "hook", type: .webhook, name: "Hook", config: ["path": "h", "secret": "owm_key"]),
            ]
        )
        let uses = CredentialRepository.references(to: "owm_key", in: [flow])
        #expect(uses.map(\.actionSlug) == ["fetch", "nested", "hook"])
        #expect(uses.allSatisfy { $0.flowSlug == "weather" })

        let repository = try CredentialRepository(database: AppDatabase.inMemory())
        let saved = try await FlowRepository(database: repository.database).save(flow)
        let stored = try await repository.references(to: "owm_key")
        #expect(stored.count == 3)
        #expect(saved.slug.rawValue == "weather")
        #expect(try await repository.references(to: "nobody").isEmpty)
    }

    private func action(_ slug: String, config: [String: JSONValue]) throws -> Action {
        try Action(slug: #require(Slug(rawValue: slug)), type: .httpRequest, name: slug, config: config)
    }
}
