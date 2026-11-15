// CredentialsModelTests — name validation, create/usage, delete guard, edit, replace and date formatting for
// the Credentials view (task 6.12, ADR 0019). Secrets are the placeholder "example".

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

private struct FailingStore: SecretStore {
    struct Boom: Error, CustomStringConvertible {
        let description: String
    }

    func secret(named _: String) async throws -> String? {
        nil
    }

    func setSecret(_ value: String, named _: String) async throws {
        throw Boom(description: "rejected \(value)")
    }

    func deleteSecret(named _: String) async throws {
        throw Boom(description: "nope")
    }

    func names() async throws -> [String] {
        []
    }
}

private func httpFlow(slug: String, action: String, url: String) -> Flow {
    Flow(
        slug: Slug(rawValue: slug) ?? "flow", name: slug,
        actions: [Action(
            slug: Slug(rawValue: action) ?? "act", type: .httpRequest, name: action,
            config: ["url": .string(url)], position: Point(x: 0, y: 0)
        )]
    )
}

@MainActor
private struct Fixture {
    let store: InMemorySecretStore
    let repository: CredentialRepository
    let model: CredentialsModel
    let clock = Date(timeIntervalSince1970: 1_800_000_000)

    init(secrets: [String: String] = [:], flows: [Flow]? = nil) throws {
        store = InMemorySecretStore(secrets)
        repository = try CredentialRepository(database: AppDatabase.inMemory())
        let clock = clock
        let source: (@MainActor () -> [Flow])? = if let flows {
            { flows }
        } else {
            nil
        }
        model = CredentialsModel(secretStore: store, repository: repository, flowSource: source, now: { clock })
    }
}

@Suite("Credentials model")
@MainActor
struct CredentialsModelTests {
    // MARK: Names

    @Test("names follow the slug grammar")
    func nameGrammar() throws {
        let fixture = try Fixture()
        #expect(fixture.model.nameIssue(for: "owm_key") == nil)
        #expect(fixture.model.nameIssue(for: "Owm") == .invalid)
        #expect(fixture.model.nameIssue(for: "1key") == .invalid)
        #expect(fixture.model.nameIssue(for: "my-key") == .invalid)
        #expect(fixture.model.nameIssue(for: "") == .invalid)
    }

    @Test("a taken name is flagged after create")
    func nameUniqueness() async throws {
        let fixture = try Fixture()
        #expect(await fixture.model.create(name: "token", kind: .bearer, secret: "example", note: nil))
        #expect(fixture.model.nameIssue(for: "token") == .taken)
        #expect(await !fixture.model.create(name: "token", kind: .bearer, secret: "example", note: nil))
    }

    @Test("create refuses an invalid name or an empty secret and writes nothing")
    func createRefusals() async throws {
        let fixture = try Fixture()
        #expect(await !fixture.model.create(name: "Bad Name", kind: .custom, secret: "example", note: nil))
        #expect(await !fixture.model.create(name: "ok_name", kind: .custom, secret: "", note: nil))
        #expect(try await fixture.store.names().isEmpty)
        #expect(try await fixture.repository.all().isEmpty)
    }

    // MARK: Create

    @Test("create stores the secret, writes metadata with createdAt, and lists the name")
    func createWritesBoth() async throws {
        let fixture = try Fixture()
        #expect(await fixture.model.create(name: "owm_key", kind: .apiKey, secret: "example", note: "  weather  "))
        #expect(try await fixture.store.secret(named: "owm_key") == "example")
        let row = try #require(await fixture.repository.credential(named: "owm_key"))
        #expect(row.kind == .apiKey)
        #expect(row.note == "weather")
        #expect(row.createdAt == fixture.clock)
        #expect(fixture.model.names == ["owm_key"])
        #expect(fixture.model.isLoaded)
    }

    @Test("an empty note is stored as nil")
    func emptyNote() async throws {
        let fixture = try Fixture()
        await fixture.model.create(name: "a", kind: .custom, secret: "example", note: "   ")
        #expect(try await fixture.repository.credential(named: "a")?.note == nil)
    }

    @Test("names are sorted and merge secrets with metadata rows")
    func namesMerge() async throws {
        let fixture = try Fixture(secrets: ["zeta": "example"])
        await fixture.model.create(name: "alpha", kind: .basic, secret: "example", note: nil)
        try await fixture.repository.upsert(CredentialRecord(name: "orphan"))
        await fixture.model.refresh()
        #expect(fixture.model.names == ["alpha", "orphan", "zeta"])
    }

    @Test("a secret with no metadata row shows as Custom and gets a row on first edit")
    func secretWithoutRow() async throws {
        let fixture = try Fixture(secrets: ["legacy": "example"])
        await fixture.model.refresh()
        let item = try #require(fixture.model.item(named: "legacy"))
        #expect(item.kind == .custom)
        #expect(!item.hasMetadata)
        #expect(try await fixture.repository.credential(named: "legacy") == nil)
        #expect(await fixture.model.update(name: "legacy", kind: .bearer, note: "x"))
        #expect(try await fixture.repository.credential(named: "legacy")?.kind == .bearer)
        #expect(fixture.model.item(named: "legacy")?.hasMetadata == true)
    }

    // MARK: Usage

    @Test("usage counts actions that reference the name, from the flow source")
    func usageFromFlowSource() async throws {
        let flows = [
            httpFlow(slug: "weather", action: "fetch", url: "https://x.test/?k={{ credentials.owm_key }}"),
            httpFlow(slug: "other", action: "call", url: "https://x.test/{{ credentials.unrelated }}"),
        ]
        let fixture = try Fixture(flows: flows)
        await fixture.model.create(name: "owm_key", kind: .apiKey, secret: "example", note: nil)
        let item = try #require(fixture.model.item(named: "owm_key"))
        #expect(item.useCount == 1)
        #expect(item.uses == [CredentialUse(flowSlug: "weather", actionSlug: "fetch")])
    }

    @Test("usage falls back to the stored Flows when no flow source is given")
    func usageFromRepository() async throws {
        let fixture = try Fixture()
        try await FlowRepository(database: fixture.repository.database)
            .save(httpFlow(slug: "weather", action: "fetch", url: "{{ credentials.owm_key }}"))
        await fixture.model.create(name: "owm_key", kind: .apiKey, secret: "example", note: nil)
        #expect(fixture.model.uses(of: "owm_key").count == 1)
    }

    @Test("an unreferenced credential has no uses")
    func noUses() async throws {
        let fixture = try Fixture(flows: [])
        await fixture.model.create(name: "free", kind: .custom, secret: "example", note: nil)
        #expect(fixture.model.uses(of: "free").isEmpty)
    }

    // MARK: Delete

    @Test("delete is blocked while referenced and returns the list; nothing is removed")
    func deleteBlocked() async throws {
        let flows = [httpFlow(slug: "weather", action: "fetch", url: "$credential:owm_key")]
        let fixture = try Fixture(flows: flows)
        await fixture.model.create(name: "owm_key", kind: .apiKey, secret: "example", note: nil)
        let outcome = await fixture.model.delete(name: "owm_key")
        #expect(outcome == .blocked([CredentialUse(flowSlug: "weather", actionSlug: "fetch")]))
        #expect(try await fixture.store.secret(named: "owm_key") == "example")
        #expect(try await fixture.repository.credential(named: "owm_key") != nil)
    }

    @Test("delete removes the secret and the row when unreferenced")
    func deleteWorks() async throws {
        let fixture = try Fixture(flows: [])
        await fixture.model.create(name: "gone", kind: .custom, secret: "example", note: nil)
        #expect(await fixture.model.delete(name: "gone") == .deleted)
        #expect(try await fixture.store.secret(named: "gone") == nil)
        #expect(try await fixture.repository.credential(named: "gone") == nil)
        #expect(fixture.model.items.isEmpty)
    }

    @Test("delete asks for Touch ID after the uses check; a refusal keeps the credential (ADR 0038)")
    func deleteAsksAfterUsesCheck() async throws {
        let host = StubHostServices()
        host.answer = false
        let flows = [httpFlow(slug: "weather", action: "fetch", url: "$credential:owm_key")]
        let store = InMemorySecretStore()
        let repository = try CredentialRepository(database: AppDatabase.inMemory())
        let model = CredentialsModel(
            secretStore: store, repository: repository, flowSource: { flows },
            confirmSensitive: { await host.confirmSensitiveAction(reason: $0) }
        )
        await model.create(name: "owm_key", kind: .apiKey, secret: "example", note: nil)
        await model.create(name: "gone", kind: .custom, secret: "example", note: nil)
        if case .blocked = await model.delete(name: "owm_key") {} else {
            Issue.record("a referenced credential is blocked first")
        }
        #expect(host.reasons.isEmpty, "a blocked delete never asks")

        #expect(await model.delete(name: "gone") == .cancelled)
        #expect(host.reasons == ["delete the credential “gone”"])
        #expect(try await store.secret(named: "gone") == "example")
        #expect(try await repository.credential(named: "gone") != nil)

        host.answer = true
        #expect(await model.delete(name: "gone") == .deleted)
        #expect(host.reasons.count == 2)
        #expect(try await store.secret(named: "gone") == nil)
    }

    @Test("delete unblocks once the Flow no longer references the credential")
    func deleteAfterUnreference() async throws {
        let box = FlowBox([httpFlow(slug: "weather", action: "fetch", url: "{{ credentials.k }}")])
        let store = InMemorySecretStore()
        let repository = try CredentialRepository(database: AppDatabase.inMemory())
        let model = CredentialsModel(secretStore: store, repository: repository, flowSource: { box.flows })
        await model.create(name: "k", kind: .custom, secret: "example", note: nil)
        if case .blocked = await model.delete(name: "k") {} else {
            Issue.record("expected blocked")
        }
        box.flows = [httpFlow(slug: "weather", action: "fetch", url: "none")]
        #expect(await model.delete(name: "k") == .deleted)
    }

    // MARK: Edit and replace

    @Test("edit changes kind and note and keeps createdAt")
    func editKindNote() async throws {
        let fixture = try Fixture()
        await fixture.model.create(name: "k", kind: .apiKey, secret: "example", note: "old")
        #expect(await fixture.model.update(name: "k", kind: .basic, note: "new"))
        let row = try #require(await fixture.repository.credential(named: "k"))
        #expect(row.kind == .basic)
        #expect(row.note == "new")
        #expect(row.createdAt == fixture.clock)
        #expect(try await fixture.store.secret(named: "k") == "example")
    }

    @Test("clearing the note stores nil")
    func clearNote() async throws {
        let fixture = try Fixture()
        await fixture.model.create(name: "k", kind: .apiKey, secret: "example", note: "old")
        await fixture.model.update(name: "k", kind: .apiKey, note: "")
        #expect(fixture.model.item(named: "k")?.note == nil)
    }

    @Test("replace updates the store and leaves metadata exactly as it was")
    func replaceSecret() async throws {
        let fixture = try Fixture()
        await fixture.model.create(name: "k", kind: .bearer, secret: "example", note: "n")
        let before = try await fixture.repository.credential(named: "k")
        #expect(await fixture.model.replaceSecret(name: "k", with: "example-2"))
        #expect(try await fixture.store.secret(named: "k") == "example-2")
        #expect(try await fixture.repository.credential(named: "k") == before)
    }

    @Test("replace refuses an empty value or an unknown name")
    func replaceRefusals() async throws {
        let fixture = try Fixture()
        await fixture.model.create(name: "k", kind: .bearer, secret: "example", note: nil)
        #expect(await !fixture.model.replaceSecret(name: "k", with: ""))
        #expect(await !fixture.model.replaceSecret(name: "missing", with: "example"))
        #expect(try await fixture.store.secret(named: "k") == "example")
    }

    @Test("metadata rows never contain the secret value")
    func metadataHoldsNoSecret() async throws {
        let fixture = try Fixture()
        let value = "example-sentinel-value"
        await fixture.model.create(name: "k", kind: .apiKey, secret: value, note: "n")
        let row = try #require(await fixture.repository.credential(named: "k"))
        #expect(!String(describing: row).contains(value))
        #expect(!String(describing: fixture.model.items).contains(value))
    }

    // MARK: Failures

    @Test("a failing store gives a fixed message that does not echo the error or the secret")
    func failureMessage() async throws {
        let model = try CredentialsModel(
            secretStore: FailingStore(), repository: CredentialRepository(database: AppDatabase.inMemory())
        )
        #expect(await !model.create(name: "k", kind: .custom, secret: "example-sentinel", note: nil))
        #expect(model.errorMessage == CredentialsMessages.saveFailed)
        #expect(model.errorMessage?.contains("example-sentinel") == false)
        model.clearError()
        #expect(model.errorMessage == nil)
    }

    // MARK: Search and formatting

    @Test("search filters by name and note")
    func search() async throws {
        let fixture = try Fixture()
        await fixture.model.create(name: "owm_key", kind: .apiKey, secret: "example", note: "Weather")
        await fixture.model.create(name: "push", kind: .custom, secret: "example", note: nil)
        fixture.model.search = "owm"
        #expect(fixture.model.visibleItems.map(\.name) == ["owm_key"])
        fixture.model.search = "WEATHER"
        #expect(fixture.model.visibleItems.map(\.name) == ["owm_key"])
        fixture.model.search = ""
        #expect(fixture.model.visibleItems.count == 2)
    }

    @Test("last used reads never, just now, minutes, hours, yesterday and days")
    func relativeFormatting() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ seconds: Double) -> String {
            CredentialsFormat.relative(now.addingTimeInterval(-seconds), now: now)
        }
        #expect(CredentialsFormat.relative(nil, now: now) == "never")
        #expect(ago(10) == "just now")
        #expect(ago(5 * 60) == "5 min ago")
        #expect(ago(3 * 3600) == "3 h ago")
        #expect(ago(30 * 3600) == "yesterday")
        #expect(ago(4 * 86400) == "4 d ago")
    }

    @Test("kind and usage labels")
    func labels() {
        #expect(CredentialKind.allCases.map(CredentialsFormat.kindLabel) == [
            "API key", "Bearer token", "Basic auth", "Custom",
        ])
        #expect(CredentialsFormat.usageLabel(1) == "1 action")
        #expect(CredentialsFormat.usageLabel(3) == "3 actions")
    }
}

@MainActor
private final class FlowBox {
    var flows: [Flow]
    init(_ flows: [Flow]) {
        self.flows = flows
    }
}
