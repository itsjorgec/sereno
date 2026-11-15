// CredentialResolverTests — only the run's own placeholders resolve; every other `$credential:` text is left as
// it is (ADR 0023 §2 and ADR 0019, 2026-11-15 notes).

import FlowEngine
import FlowServices
import Foundation
import Testing

@Suite("Credential resolver (ADR 0023 §2, 2026-11-15)")
struct CredentialResolverTests {
    private let store = InMemorySecretStore(["token": "t-2", "tok": "t-1"])
    private let nonce = CredentialPlaceholder.makeNonce()

    private func placeholder(_ name: String) -> String {
        CredentialPlaceholder.placeholder(for: name, nonce: nonce).stringValue ?? ""
    }

    private var trusted: [String: String] {
        [placeholder("token"): "token", placeholder("tok"): "tok"]
    }

    @Test("Trusted placeholders resolve whole or embedded, the longer one winning where they overlap")
    func trustedResolve() async throws {
        let token = placeholder("token")
        let tok = placeholder("tok")
        #expect(try await CredentialResolver.resolve(token, trusted: trusted, using: store) == "t-2")
        #expect(try await CredentialResolver.resolve("Bearer \(token).", trusted: trusted, using: store)
            == "Bearer t-2.")
        #expect(try await CredentialResolver.resolve("\(tok)\(token)\(tok)", trusted: trusted, using: store)
            == "t-1t-2t-1")
        #expect(try await CredentialResolver.resolve("plain", trusted: trusted, using: store) == "plain")
    }

    @Test("Bare, stale and forged placeholders stay literal; an empty trusted set resolves nothing")
    func untrustedStaysLiteral() async throws {
        let stale = CredentialPlaceholder.placeholder(for: "token").stringValue ?? ""
        for text in ["$credential:token", "x $credential:token y", stale, "$credential:\(nonce):", "$credential:"] {
            #expect(try await CredentialResolver.resolve(text, trusted: trusted, using: store) == text)
        }
        let token = placeholder("token")
        #expect(try await CredentialResolver.resolve(token, trusted: [:], using: store) == token)
        #expect(try await CredentialResolver.resolve("$credential:token \(token)", trusted: trusted, using: store)
            == "$credential:token t-2")
    }

    @Test("A trusted placeholder whose secret is gone is unknownCredential")
    func goneIsUnknown() async {
        let gone = placeholder("gone")
        await #expect(throws: CredentialResolver.Failure.unknownCredential("gone")) {
            try await CredentialResolver.resolve(gone, trusted: [gone: "gone"], using: store)
        }
    }

    @Test("replacingNames replaces whole tokens only and keeps the rest")
    func replacingNames() {
        let output = CredentialPlaceholderScanner.replacingNames(
            in: "$credential:tok/$credential:token $credential:nope $credential: end"
        ) { name in name == "nope" ? nil : "<\(name)>" }
        #expect(output == "<tok>/<token> $credential:nope $credential: end")
        #expect(CredentialPlaceholderScanner.replacingNames(in: "no marker") { _ in "x" } == "no marker")
    }
}
