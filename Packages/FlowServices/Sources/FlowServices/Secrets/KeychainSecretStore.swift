// KeychainSecretStore — the production SecretStore over the data-protection Keychain (PRD §5.5, §13;
// ADR 0019, ADR 0026 §5, D-18).
//
// NOT unit-tested: the data-protection keychain (`kSecUseDataProtectionKeychain`) needs a signed app bundle
// with a keychain access group, which `swift test` does not have. The Security calls are verified in the
// running app; the SQL side (the `credentials` rows, migration v003) is tested through `FlowStore`'s
// `CredentialRepository`, and everything above `SecretStore` is tested against `InMemorySecretStore`.

import FlowStore
import Foundation

/// What the Credentials view shows about a credential: never the secret (DESIGN §10).
public struct CredentialMetadata: Sendable, Hashable {
    public var name: String
    public var kind: CredentialKind
    public var createdAt: Date?
    public var lastUsedAt: Date?
    public var note: String?

    public init(
        name: String,
        kind: CredentialKind = .custom,
        createdAt: Date? = nil,
        lastUsedAt: Date? = nil,
        note: String? = nil
    ) {
        self.name = name
        self.kind = kind
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.note = note
    }
}

#if canImport(Security)
    import Security

    /// A failed Keychain call, carrying the `OSStatus` and its system message.
    public struct KeychainError: Error, Sendable, Hashable, CustomStringConvertible {
        public let status: OSStatus
        public let message: String

        public init(status: OSStatus) {
            self.status = status
            message = (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
        }

        public var description: String {
            "Keychain error \(status): \(message)"
        }
    }

    /// Stores each secret as one generic-password item (ADR 0019): class `kSecClassGenericPassword`, data-
    /// protection keychain, service `<bundle id>.credentials`, account = credential name, accessible after first
    /// unlock on this device only. The `credentials` row holds the item's persistent reference and the metadata
    /// the Credentials view shows; the secret never touches SQLite, logs or exports (PRD §5.5).
    public actor KeychainSecretStore: SecretStore {
        private let service: String
        private let repository: CredentialRepository

        /// - Parameter service: `<bundle id>.credentials` (ADR 0019).
        public init(service: String, database: AppDatabase) {
            self.service = service
            repository = CredentialRepository(database: database)
        }

        public func secret(named name: String) async throws -> String? {
            guard let row = try await repository.credential(named: name) else { return nil }
            var data: Data?
            if let reference = row.keychainRef {
                data = try copyData([kSecValuePersistentRef: reference])
            }
            if data == nil {
                data = try copyData(itemQuery(name))
            }
            guard let data else { return nil }
            try await repository.touchLastUsed(named: name)
            return String(data: data, encoding: .utf8)
        }

        public func setSecret(_ value: String, named name: String) async throws {
            let query = itemQuery(name)
            let attributes: [CFString: Any] = [
                kSecValueData: Data(value.utf8),
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            let reference: Data
            switch updated {
            case errSecSuccess:
                guard let found = try copyReference(query) else { throw KeychainError(status: errSecItemNotFound) }
                reference = found
            case errSecItemNotFound:
                reference = try add(query.merging(attributes) { $1 })
            default:
                throw KeychainError(status: updated)
            }
            var row = try await repository.credential(named: name)
                ?? CredentialRecord(name: name, createdAt: Date())
            row.keychainRef = reference
            try await repository.upsert(row)
        }

        public func deleteSecret(named name: String) async throws {
            let status = SecItemDelete(itemQuery(name) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            try await repository.delete(named: name)
        }

        public func names() async throws -> [String] {
            try await repository.all().map(\.name)
        }

        /// Every credential's metadata, sorted by name, for the Credentials view (DESIGN §10).
        public func metadata() async throws -> [CredentialMetadata] {
            try await repository.all().map {
                CredentialMetadata(
                    name: $0.name,
                    kind: $0.kind,
                    createdAt: $0.createdAt,
                    lastUsedAt: $0.lastUsedAt,
                    note: $0.note
                )
            }
        }

        /// Sets the credential's kind; a no-op for an unknown name.
        public func setKind(_ kind: CredentialKind, named name: String) async throws {
            try await repository.setKind(kind, named: name)
        }

        /// Sets or clears the credential's note; a no-op for an unknown name.
        public func setNote(_ note: String?, named name: String) async throws {
            try await repository.setNote(note, named: name)
        }

        // MARK: - Security calls

        /// The attributes that identify the item (ADR 0019).
        private func itemQuery(_ name: String) -> [CFString: Any] {
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: name,
                kSecUseDataProtectionKeychain: true,
            ]
        }

        private func add(_ attributes: [CFString: Any]) throws -> Data {
            var query = attributes
            query[kSecReturnPersistentRef] = true
            var result: CFTypeRef?
            let status = SecItemAdd(query as CFDictionary, &result)
            guard status == errSecSuccess else { throw KeychainError(status: status) }
            guard let reference = result as? Data else { throw KeychainError(status: errSecInternalError) }
            return reference
        }

        private func copyReference(_ query: [CFString: Any]) throws -> Data? {
            var request = query
            request[kSecReturnPersistentRef] = true
            request[kSecMatchLimit] = kSecMatchLimitOne
            return try copy(request) as? Data
        }

        private func copyData(_ query: [CFString: Any]) throws -> Data? {
            var request = query
            request[kSecReturnData] = true
            request[kSecMatchLimit] = kSecMatchLimitOne
            return try copy(request) as? Data
        }

        /// `nil` for `errSecItemNotFound`; throws for every other failure.
        private func copy(_ query: [CFString: Any]) throws -> CFTypeRef? {
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound {
                return nil
            }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
            return result
        }
    }
#endif
