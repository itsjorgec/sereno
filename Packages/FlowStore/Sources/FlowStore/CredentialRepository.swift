// CredentialRepository — the `credentials` metadata rows (PRD §9.1, §5.5; ADR 0019, ADR 0026 §5).
import FlowEngine
import Foundation
import GRDB

/// Where a Flow uses a credential: the Flow and the action whose config mentions it (DESIGN §10 delete guard).
public struct CredentialUse: Sendable, Hashable {
    public var flowSlug: String
    public var actionSlug: String

    public init(flowSlug: String, actionSlug: String) {
        self.flowSlug = flowSlug
        self.actionSlug = actionSlug
    }
}

/// Reads and writes the `credentials` rows. Holds names, Keychain references and metadata — never a secret.
public struct CredentialRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    /// Inserts or replaces the row for `record.name`.
    public func upsert(_ record: CredentialRecord) async throws {
        try await database.write { db in try record.save(db) }
    }

    /// The row named `name`, or `nil`.
    public func credential(named name: String) async throws -> CredentialRecord? {
        try await database.read { db in try CredentialRecord.fetchOne(db, key: name) }
    }

    /// Every row, sorted by name.
    public func all() async throws -> [CredentialRecord] {
        try await database.read { db in try CredentialRecord.order(Column("name")).fetchAll(db) }
    }

    /// Deletes the row; `false` when there was none.
    @discardableResult
    public func delete(named name: String) async throws -> Bool {
        try await database.write { db in try CredentialRecord.deleteOne(db, key: name) }
    }

    /// Stamps `last_used_at` on an existing row; a no-op when the row is absent.
    public func touchLastUsed(named name: String, at now: Date = Date()) async throws {
        try await database.write { db in
            try db.execute(
                sql: "UPDATE credentials SET last_used_at = ? WHERE name = ?",
                arguments: [StoreTimestamp.string(from: now), name]
            )
        }
    }

    /// Sets the kind on an existing row; a no-op when the row is absent.
    public func setKind(_ kind: CredentialKind, named name: String) async throws {
        try await database.write { db in
            try db.execute(sql: "UPDATE credentials SET kind = ? WHERE name = ?", arguments: [kind.rawValue, name])
        }
    }

    /// Sets (or clears, with `nil`) the note on an existing row; a no-op when the row is absent.
    public func setNote(_ note: String?, named name: String) async throws {
        try await database.write { db in
            try db.execute(sql: "UPDATE credentials SET note = ? WHERE name = ?", arguments: [note, name])
        }
    }
}

// MARK: - Usage scan

public extension CredentialRepository {
    /// The actions in `flows` whose config strings mention credential `name`, as `credentials.<name>` inside
    /// a template or as `$credential:<name>` (ADR 0023 §2), so the Credentials view can count uses before a
    /// delete (DESIGN §10). Every string in every action's config is scanned, nested values included; a name
    /// only matches whole (`credentials.api` does not match `api_key`), using the placeholder scanner's
    /// name alphabet `[A-Za-z0-9_.-]`.
    static func references(to name: String, in flows: [Flow]) -> [CredentialUse] {
        var uses: [CredentialUse] = []
        for flow in flows {
            for action in flow.actions where usesCredential(action, name) {
                uses.append(CredentialUse(flowSlug: flow.slug.rawValue, actionSlug: action.slug.rawValue))
            }
        }
        return uses
    }

    /// ``references(to:in:)`` over every stored Flow.
    func references(to name: String) async throws -> [CredentialUse] {
        let flows = try await FlowRepository(database: database).allFlows()
        return Self.references(to: name, in: flows)
    }
}

private extension CredentialRepository {
    /// Template mentions anywhere in the config, plus the Webhook trigger's `secret` field, which names a
    /// credential outright (PRD §7.1 T3, ADR 0026 §5).
    static func usesCredential(_ action: Action, _ name: String) -> Bool {
        if action.type == .webhook, action.config["secret"]?.stringValue == name {
            return true
        }
        return action.config.values.contains { mentions($0, name) }
    }

    static func mentions(_ value: JSONValue, _ name: String) -> Bool {
        switch value {
        case let .string(text):
            contains(text, marker: "$credential:" + name, boundaryBefore: false)
                || contains(text, marker: "credentials." + name, boundaryBefore: true)
        case let .array(elements):
            elements.contains { mentions($0, name) }
        case let .object(members):
            members.values.contains { mentions($0, name) }
        default:
            false
        }
    }

    /// Whether `marker` occurs in `text` not followed by another name character (and, for `credentials.`, not
    /// preceded by one, so `mycredentials.x` is not a reference).
    static func contains(_ text: String, marker: String, boundaryBefore: Bool) -> Bool {
        var searchRange = text.startIndex ..< text.endIndex
        while let found = text.range(of: marker, range: searchRange) {
            let after = found.upperBound == text.endIndex || !isNameCharacter(text[found.upperBound])
            let before = !boundaryBefore || found.lowerBound == text.startIndex
                || !isNameCharacter(text[text.index(before: found.lowerBound)])
            if after, before {
                return true
            }
            searchRange = found.upperBound ..< text.endIndex
        }
        return false
    }

    static func isNameCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "." || character == "-"
    }
}
