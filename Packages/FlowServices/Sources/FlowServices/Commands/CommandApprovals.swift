// CommandApprovals — the HMAC that makes a `command_approvals` row trustworthy (ADR 0042 §8), the key's store, and
// the fail-closed approval store `AppRuntime` uses unless the host passes the real one.
//
// The MAC is HMAC-SHA256 over `CommandApprovalRecord.macMessage` (`"v1\n" + slug + "\n" + sha256 + "\n" +
// approved_at`) with a 256-bit key generated on the first approval. The key is NOT a credential: it has its own
// store (like the MCP token, ADR 0039 §3), so it never appears in `SecretStore.names()`, Credentials, templates,
// exports, backups, diagnostics or a log line. `KeychainCommandApprovalKeyStore` is not unit-tested, like
// `KeychainSecretStore`: the data-protection Keychain needs a signed app bundle.

import CryptoKit
import FlowEngine
import Foundation

// MARK: - Key store

/// Where the approval MAC key lives (ADR 0042 §8: the data-protection Keychain in the app).
public protocol CommandApprovalKeyStore: Sendable {
    /// The stored 32-byte key, or `nil` when none was ever created.
    func approvalKey() async throws -> Data?
    /// Creates or replaces the key.
    func setApprovalKey(_ key: Data) async throws
}

/// The key in memory for the process lifetime (tests, previews).
public actor InMemoryCommandApprovalKeyStore: CommandApprovalKeyStore {
    private var stored: Data?

    public init(_ key: Data? = nil) {
        stored = key
    }

    public func approvalKey() -> Data? {
        stored
    }

    public func setApprovalKey(_ key: Data) {
        stored = key
    }
}

#if canImport(Security)
    import Security

    /// The key as one generic-password item of the data-protection Keychain: service `<bundle id>.commands`, account
    /// `sereno.commands.approval-key`, accessible after first unlock on this device only (ADR 0042 §8, ADR 0019's
    /// attributes). Never exported, never listed with the credentials.
    public actor KeychainCommandApprovalKeyStore: CommandApprovalKeyStore {
        public static let account = "sereno.commands.approval-key"
        private let service: String

        /// - Parameter service: `<bundle id>.commands`; the default reads the bundle identifier of the running app.
        public init(service: String = (Bundle.main.bundleIdentifier ?? "sereno") + ".commands") {
            self.service = service
        }

        public func approvalKey() throws -> Data? {
            var request = itemQuery
            request[kSecReturnData] = true
            request[kSecMatchLimit] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(request as CFDictionary, &result)
            if status == errSecItemNotFound {
                return nil
            }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
            return result as? Data
        }

        public func setApprovalKey(_ key: Data) throws {
            let attributes: [CFString: Any] = [
                kSecValueData: key,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updated = SecItemUpdate(itemQuery as CFDictionary, attributes as CFDictionary)
            switch updated {
            case errSecSuccess:
                return
            case errSecItemNotFound:
                let status = SecItemAdd(itemQuery.merging(attributes) { $1 } as CFDictionary, nil)
                guard status == errSecSuccess else { throw KeychainError(status: status) }
            default:
                throw KeychainError(status: updated)
            }
        }

        private var itemQuery: [CFString: Any] {
            [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecAttrAccount: Self.account,
                kSecUseDataProtectionKeychain: true,
            ]
        }
    }
#endif

// MARK: - Fail-closed store

/// Why an approval could not be written.
public enum CommandApprovalStoreError: Error, Sendable, Hashable {
    /// The runtime has no approval store (stopped, or the host passed none): nothing can be approved or run.
    case unavailable
}

/// The approval store `AppRuntime` uses unless the host passes the real one: reads return nothing, writes throw
/// (ADR 0042 §8: fail closed, so no command runs without the database-backed store).
public struct UnavailableCommandApprovalStore: CommandApprovalStore {
    public init() {}

    public func commandApprovals() async throws -> [CommandApprovalRecord] {
        []
    }

    public func commandApproval(slug _: String) async throws -> CommandApprovalRecord? {
        nil
    }

    public func saveCommandApproval(_: CommandApprovalRecord) async throws {
        throw CommandApprovalStoreError.unavailable
    }

    public func revokeCommandApproval(slug _: String) async throws {
        throw CommandApprovalStoreError.unavailable
    }
}

// MARK: - MAC

/// Seals and verifies approval records with the Keychain key (ADR 0042 §8). A record whose MAC does not verify, or
/// any record while the key cannot be read, counts as no approval ("Needs approval").
actor CommandApprovals {
    private let keys: any CommandApprovalKeyStore
    private var cachedKey: SymmetricKey?

    init(keys: any CommandApprovalKeyStore) {
        self.keys = keys
    }

    /// Whether `record.mac` is the HMAC of its message under the stored key; `false` without a key.
    func isValid(_ record: CommandApprovalRecord) async -> Bool {
        guard let key = await existingKey(), let mac = Self.bytes(fromHex: record.mac) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: record.macMessage, using: key)
    }

    /// A record for `slug` at `sha256`, stamped `approvedAt` (whole seconds) and MACed; creates the key on the
    /// first approval.
    func seal(slug: String, sha256: String, approvedAt: Date, content: Data) async throws -> CommandApprovalRecord {
        let key = try await keyCreatingIfNeeded()
        let stamp = CommandApprovalRecord.wholeSeconds(approvedAt)
        let message = CommandApprovalRecord.macMessage(slug: slug, sha256: sha256, approvedAt: stamp)
        return CommandApprovalRecord(
            slug: slug, sha256: sha256, approvedAt: stamp, content: content, mac: Self.mac(message, key: key)
        )
    }

    /// Lowercase hex HMAC-SHA256 of `message`.
    static func mac(_ message: Data, key: SymmetricKey) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: key)).hexString
    }

    /// Lowercase hex SHA-256 of `data`.
    static func sha256(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).hexString
    }

    private func existingKey() async -> SymmetricKey? {
        if let cachedKey {
            return cachedKey
        }
        guard let data = try? await keys.approvalKey(), data.count == 32 else { return nil }
        let key = SymmetricKey(data: data)
        cachedKey = key
        return key
    }

    private func keyCreatingIfNeeded() async throws -> SymmetricKey {
        if let cachedKey {
            return cachedKey
        }
        // A read error is thrown, never answered with a new key: replacing an unreadable key would silently void
        // every approval.
        if let data = try await keys.approvalKey(), data.count == 32 {
            let key = SymmetricKey(data: data)
            cachedKey = key
            return key
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        try await keys.setApprovalKey(data)
        cachedKey = key
        return key
    }

    private static func bytes(fromHex text: String) -> Data? {
        guard text.count == 64 else { return nil }
        var data = Data(capacity: 32)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index ..< next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }
}
