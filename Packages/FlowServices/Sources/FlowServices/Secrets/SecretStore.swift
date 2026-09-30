// SecretStore — the only door to credential values (PRD §5.5, ADR 0019, ADR 0026 §5).
//
// Two consumers exist by design: the HTTP Request executor at send time and the Webhook listener's secret
// check. Everything else sees credential *names* only (ADR 0023 §2 placeholders).

import Foundation

/// Reads and writes credential secrets by name (ADR 0019). `KeychainSecretStore` is the production
/// implementation; `InMemorySecretStore` serves tests and "Test this action" runs.
public protocol SecretStore: Sendable {
    /// The secret for `name`, or `nil` when no credential has that name.
    func secret(named name: String) async throws -> String?
    /// Creates or replaces the secret for `name`.
    func setSecret(_ value: String, named name: String) async throws
    /// Removes the credential; a no-op when it does not exist.
    func deleteSecret(named name: String) async throws
    /// Every credential name, sorted, for `{{ credentials.<name> }}` placeholders and the autocomplete.
    func names() async throws -> [String]
}

/// A `SecretStore` that holds secrets in memory for the process lifetime.
public actor InMemorySecretStore: SecretStore {
    private var secrets: [String: String]

    public init(_ secrets: [String: String] = [:]) {
        self.secrets = secrets
    }

    public func secret(named name: String) -> String? {
        secrets[name]
    }

    public func setSecret(_ value: String, named name: String) {
        secrets[name] = value
    }

    public func deleteSecret(named name: String) {
        secrets[name] = nil
    }

    public func names() -> [String] {
        secrets.keys.sorted()
    }
}

/// Resolves `$credential:<name>` placeholders (ADR 0023 §2) inside a rendered value, in exactly the places a
/// sending executor allows them (ADR 0026 §2). Shared by HTTP Request and the Webhook secret check.
public enum CredentialResolver {
    public enum Failure: Error, Sendable, Hashable {
        /// A placeholder named a credential the store does not have.
        case unknownCredential(String)
    }

    /// Replaces every `$credential:<name>` occurrence in `text` with the secret. A string that is exactly one
    /// placeholder becomes the whole secret; embedded placeholders (`Bearer $credential:token`) are
    /// substituted in place.
    public static func resolve(_ text: String, using store: any SecretStore) async throws -> String {
        guard text.contains(CredentialPlaceholderScanner.prefix) else { return text }
        var output = text
        for name in CredentialPlaceholderScanner.names(in: text) {
            guard let secret = try await store.secret(named: name) else { throw Failure.unknownCredential(name) }
            output = output.replacingOccurrences(of: CredentialPlaceholderScanner.prefix + name, with: secret)
        }
        return output
    }
}

/// Finds placeholder names in text. A name runs to the first character outside `[A-Za-z0-9_.-]`.
public enum CredentialPlaceholderScanner {
    public static let prefix = "$credential:"

    public static func names(in text: String) -> [String] {
        var names: [String] = []
        var remainder = Substring(text)
        while let range = remainder.range(of: prefix) {
            let start = range.upperBound
            let end = remainder[start...].firstIndex { !Self.isNameCharacter($0) } ?? remainder.endIndex
            let name = String(remainder[start ..< end])
            if !name.isEmpty, !names.contains(name) {
                names.append(name)
            }
            remainder = remainder[end...]
        }
        return names
    }

    public static func contains(_ text: String) -> Bool {
        text.contains(prefix)
    }

    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "." || character == "-"
    }
}
