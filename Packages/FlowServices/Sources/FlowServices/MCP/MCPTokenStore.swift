// MCPTokenStore — where the MCP server's bearer token lives (ADR 0039 §3). The token is NOT a credential: it has
// no `credentials` row, no name in `SecretStore.names()`, and it never appears in Credentials, templates, exports,
// backups, diagnostics or a log line.
//
// `KeychainMCPTokenStore` is NOT unit-tested, like `KeychainSecretStore`: the data-protection keychain needs a
// signed app bundle. Everything above the protocol is tested against `InMemoryMCPTokenStore`.

import Foundation

/// Reads and writes the one MCP bearer token (ADR 0039 §3).
public protocol MCPTokenStore: Sendable {
    /// The stored token, or `nil` when none was ever created.
    func token() async throws -> String?
    /// Creates or replaces the token.
    func setToken(_ token: String) async throws
    /// Removes the token; a no-op when there is none.
    func deleteToken() async throws
}

/// A token store that holds the token in memory for the process lifetime (tests, previews).
public actor InMemoryMCPTokenStore: MCPTokenStore {
    private var stored: String?

    public init(_ token: String? = nil) {
        stored = token
    }

    public func token() -> String? {
        stored
    }

    public func setToken(_ token: String) {
        stored = token
    }

    public func deleteToken() {
        stored = nil
    }
}

/// The token's shape and comparison (ADR 0039 §3).
public enum MCPToken {
    /// 32 random bytes from `SystemRandomNumberGenerator`, base64url without padding: 43 characters.
    public static func generate() -> String {
        WebhookEvent.generateSecret()
    }

    /// Whether `supplied` equals `expected`, in time that depends only on their lengths (ADR 0039 §2 check 3).
    public static func matches(_ supplied: String, _ expected: String) -> Bool {
        WebhookEvent.constantTimeEquals(Array(supplied.utf8), Array(expected.utf8))
    }
}

#if canImport(Security)
    import Security

    /// The token as one generic-password item of the data-protection Keychain: service `<bundle id>.mcp`, account
    /// `token`, accessible after first unlock on this device only, no access control, so the server answers with
    /// nobody at the keyboard (ADR 0039 §3, ADR 0038 §5).
    public actor KeychainMCPTokenStore: MCPTokenStore {
        public static let account = "token"
        private let service: String

        /// - Parameter service: `<bundle id>.mcp`; the default reads the bundle identifier of the running app.
        public init(service: String = (Bundle.main.bundleIdentifier ?? "sereno") + ".mcp") {
            self.service = service
        }

        public func token() throws -> String? {
            var request = itemQuery
            request[kSecReturnData] = true
            request[kSecMatchLimit] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(request as CFDictionary, &result)
            if status == errSecItemNotFound {
                return nil
            }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
            return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
        }

        public func setToken(_ token: String) throws {
            let attributes: [CFString: Any] = [
                kSecValueData: Data(token.utf8),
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

        public func deleteToken() throws {
            let status = SecItemDelete(itemQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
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
