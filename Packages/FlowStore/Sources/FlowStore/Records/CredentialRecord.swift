// CredentialRecord — one row of `credentials` (PRD §9.1, ADR 0019, plus v003's metadata; ADR 0026 §5).
import Foundation
import GRDB

/// The kinds the Credentials view offers (DESIGN §10). Stored as the raw value; unknown text reads as `custom`.
public enum CredentialKind: String, Codable, Sendable, Hashable, CaseIterable {
    case apiKey = "api_key"
    case bearer
    case basic
    case custom
}

/// One row of `credentials`: the name, the Keychain persistent reference and the v003 metadata. The secret is
/// **never** a column (PRD §5.5); `keychainRef` is an opaque lookup handle.
public struct CredentialRecord: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "credentials"

    /// Primary key; the `<name>` of `{{ credentials.<name> }}` and `$credential:<name>`.
    public var name: String
    /// The persistent reference returned by `SecItemAdd` (ADR 0019); `nil` until the Keychain item exists.
    public var keychainRef: Data?
    /// The credential kind (DESIGN §10).
    public var kind: CredentialKind
    public var createdAt: Date?
    public var lastUsedAt: Date?
    public var note: String?

    public init(
        name: String,
        keychainRef: Data? = nil,
        kind: CredentialKind = .custom,
        createdAt: Date? = nil,
        lastUsedAt: Date? = nil,
        note: String? = nil
    ) {
        self.name = name
        self.keychainRef = keychainRef
        self.kind = kind
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.note = note
    }

    public init(row: Row) throws {
        name = row["name"]
        keychainRef = row["keychain_ref"]
        let kindText: String = row["kind"]
        kind = CredentialKind(rawValue: kindText) ?? .custom
        createdAt = (row["created_at"] as String?).flatMap(StoreTimestamp.date(from:))
        lastUsedAt = (row["last_used_at"] as String?).flatMap(StoreTimestamp.date(from:))
        note = row["note"]
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["name"] = name
        container["keychain_ref"] = keychainRef
        container["kind"] = kind.rawValue
        container["created_at"] = createdAt.map(StoreTimestamp.string(from:))
        container["last_used_at"] = lastUsedAt.map(StoreTimestamp.string(from:))
        container["note"] = note
    }
}
