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

    /// Replaces each occurrence of a `trusted` placeholder (placeholder text → credential name, from
    /// `CredentialPlaceholder.trusted(in:)` over the run's own context) with the secret. A string that is
    /// exactly one placeholder becomes the whole secret; embedded ones (`Bearer $credential:<nonce>:token`) are
    /// substituted in place. Every other `$credential:` text — a bare `$credential:token` arriving from data,
    /// or a placeholder carrying another run's nonce — is left as literal text (ADR 0023 §2, 2026-11-15 note).
    /// Where two trusted placeholders start at the same place, the longer wins.
    public static func resolve(
        _ text: String,
        trusted placeholders: [String: String],
        using store: any SecretStore
    ) async throws -> String {
        let prefix = CredentialPlaceholderScanner.prefix
        guard !placeholders.isEmpty, text.contains(prefix) else { return text }
        let candidates = placeholders.keys.sorted { $0.count > $1.count }
        var secrets: [String: String] = [:]
        var output = ""
        var index = text.startIndex
        while let range = text.range(of: prefix, range: index ..< text.endIndex) {
            output += text[index ..< range.lowerBound]
            let rest = text[range.lowerBound...]
            guard let match = candidates.first(where: { rest.hasPrefix($0) }), let name = placeholders[match] else {
                output += prefix
                index = range.upperBound
                continue
            }
            if secrets[name] == nil {
                guard let secret = try await store.secret(named: name) else { throw Failure.unknownCredential(name) }
                secrets[name] = secret
            }
            output += secrets[name] ?? ""
            index = rest.index(rest.startIndex, offsetBy: match.count)
        }
        output += text[index...]
        return output
    }

    /// Replaces every `$credential:<name>` occurrence in `text`, whatever produced it. Unsafe over rendered
    /// text: data that reads `$credential:<name>` would resolve. No production path calls it; it remains only
    /// until `SeamTests` moves to `resolve(_:trusted:using:)`.
    @available(*, deprecated, message: "Resolves placeholders from data; use resolve(_:trusted:using:)")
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

    /// `text` with each `$credential:<name>` token replaced by `replacement(name)`, or left as it is where
    /// that returns `nil`. Tokens are matched whole, so `$credential:tok` never touches `$credential:token`.
    public static func replacingNames(in text: String, with replacement: (String) -> String?) -> String {
        guard text.contains(prefix) else { return text }
        var output = ""
        var remainder = Substring(text)
        while let range = remainder.range(of: prefix) {
            let start = range.upperBound
            let end = remainder[start...].firstIndex { !Self.isNameCharacter($0) } ?? remainder.endIndex
            output += remainder[..<range.lowerBound]
            let name = String(remainder[start ..< end])
            output += (name.isEmpty ? nil : replacement(name)) ?? String(remainder[range.lowerBound ..< end])
            remainder = remainder[end...]
        }
        return output + remainder
    }

    public static func contains(_ text: String) -> Bool {
        text.contains(prefix)
    }

    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "." || character == "-"
    }
}
