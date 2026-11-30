// ApprovalSignatureTests — Slack HMAC and Discord Ed25519 with vectors built here from known keys (ADR 0040 test plan):
// the 5-minute window at both edges, a body altered by one byte, a header missing. Plus the token's shape.

import CryptoKit
@testable import FlowServices
import Foundation
import Testing

@Suite("Approval signatures and tokens (ADR 0040 §3, §4)")
struct ApprovalSignatureTests {
    static let now = Date(timeIntervalSince1970: 1_795_000_000)
    static let secret = "8f742231b10e8888abcd99yyyzzz85a5"
    static let body = Data("payload=%7B%22type%22%3A%22block_actions%22%7D".utf8)

    static func slack(_ signature: String?, at timestamp: String?, body: Data = body) -> Result<
        Void, ApprovalSignatureFailure
    > {
        SlackSignature.verify(signature: signature, timestamp: timestamp, body: body, secret: secret, now: now)
    }

    @Test("Slack: the signature is v0= + hex(HMAC-SHA256(secret, v0:ts:body))")
    func slackVector() {
        let stamp = "1795000000"
        var message = Data("v0:\(stamp):".utf8)
        message.append(Self.body)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data(Self.secret.utf8)))
        let expected = "v0=" + mac.map { String(format: "%02x", $0) }.joined()
        #expect(SlackSignature.signature(secret: Self.secret, timestamp: stamp, body: Self.body) == expected)
        #expect(throws: Never.self) { try Self.slack(expected, at: stamp).get() }
        #expect(throws: Never.self) { try Self.slack(
            expected.uppercased().replacingOccurrences(of: "V0=", with: "v0="),
            at: stamp
        ).get() }
    }

    @Test("Slack: the 300 s window holds at both edges and fails one second past either")
    func slackWindow() {
        for offset in [-300, 300] {
            let stamp = String(Int(Self.now.timeIntervalSince1970) + offset)
            let signature = SlackSignature.signature(secret: Self.secret, timestamp: stamp, body: Self.body)
            #expect(throws: Never.self) { try Self.slack(signature, at: stamp).get() }
        }
        for offset in [-301, 301] {
            let stamp = String(Int(Self.now.timeIntervalSince1970) + offset)
            let signature = SlackSignature.signature(secret: Self.secret, timestamp: stamp, body: Self.body)
            #expect(throws: ApprovalSignatureFailure.stale) { try Self.slack(signature, at: stamp).get() }
        }
    }

    @Test("Slack: a body altered by one byte, a wrong secret, a missing header or a bad timestamp is refused")
    func slackRefusals() {
        let stamp = "1795000000"
        let signature = SlackSignature.signature(secret: Self.secret, timestamp: stamp, body: Self.body)
        var altered = Self.body
        altered[altered.startIndex] ^= 0x01
        #expect(throws: ApprovalSignatureFailure.mismatch) { try Self.slack(signature, at: stamp, body: altered).get() }
        let wrong = SlackSignature.signature(secret: "another", timestamp: stamp, body: Self.body)
        #expect(throws: ApprovalSignatureFailure.mismatch) { try Self.slack(wrong, at: stamp).get() }
        #expect(throws: ApprovalSignatureFailure.missingHeader) { try Self.slack(nil, at: stamp).get() }
        #expect(throws: ApprovalSignatureFailure.missingHeader) { try Self.slack(signature, at: nil).get() }
        #expect(throws: ApprovalSignatureFailure.malformedTimestamp) { try Self.slack(signature, at: "17e8").get() }
        #expect(throws: ApprovalSignatureFailure.malformedSignature) { try Self.slack("v1=abc", at: stamp).get() }
    }

    static let key = Curve25519.Signing.PrivateKey()

    static func discord(_ signature: String?, at timestamp: String?, body: Data, key publicKey: String? = nil)
        -> Result<Void, ApprovalSignatureFailure>
    {
        DiscordSignature.verify(
            signature: signature, timestamp: timestamp, body: body,
            publicKey: publicKey ?? key.publicKey.rawRepresentation.hexString, now: now
        )
    }

    static func sign(_ timestamp: String, _ body: Data) throws -> String {
        try key.signature(for: Data(timestamp.utf8) + body).hexString
    }

    @Test("Discord: an Ed25519 signature over timestamp + body verifies against the public key")
    func discordVector() throws {
        let body = Data(#"{"type":1}"#.utf8)
        let stamp = "1795000000"
        let signature = try Self.sign(stamp, body)
        #expect(signature.count == 128)
        #expect(throws: Never.self) { try Self.discord(signature, at: stamp, body: body).get() }
        #expect(DiscordSignature.isValidPublicKey(Self.key.publicKey.rawRepresentation.hexString))
        #expect(!DiscordSignature.isValidPublicKey("abc"))
    }

    @Test("Discord: window edges, one altered byte, another key, missing headers")
    func discordRefusals() throws {
        let body = Data(#"{"type":3,"data":{"custom_id":"approve:x"}}"#.utf8)
        for offset in [-300, 300] {
            let stamp = String(Int(Self.now.timeIntervalSince1970) + offset)
            #expect(throws: Never.self) { try Self.discord(Self.sign(stamp, body), at: stamp, body: body).get() }
        }
        let late = String(Int(Self.now.timeIntervalSince1970) + 301)
        #expect(throws: ApprovalSignatureFailure.stale) {
            try Self.discord(Self.sign(late, body), at: late, body: body).get()
        }
        let stamp = "1795000000"
        let signature = try Self.sign(stamp, body)
        var altered = body
        altered[altered.startIndex + 3] ^= 0x01
        #expect(throws: ApprovalSignatureFailure.mismatch) {
            try Self.discord(signature, at: stamp, body: altered).get()
        }
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.hexString
        #expect(throws: ApprovalSignatureFailure.mismatch) {
            try Self.discord(signature, at: stamp, body: body, key: other).get()
        }
        #expect(throws: ApprovalSignatureFailure.missingHeader) { try Self.discord(nil, at: stamp, body: body).get() }
        #expect(throws: ApprovalSignatureFailure.missingHeader) {
            try Self.discord(signature, at: nil, body: body).get()
        }
        #expect(throws: ApprovalSignatureFailure.malformedSignature) {
            try Self.discord("zz", at: stamp, body: body).get()
        }
    }

    @Test("tokens are 43 base64url characters; the store holds their 32-byte SHA-256")
    func tokens() {
        let token = ApprovalToken.generate()
        #expect(token.count == 43)
        #expect(ApprovalToken.isWellFormed(token))
        #expect(!ApprovalToken.isWellFormed(token + "x"))
        #expect(!ApprovalToken.isWellFormed(String(token.dropLast()) + "+"))
        #expect(ApprovalToken.hash(token).count == 32)
        #expect(ApprovalToken.generate() != token)
    }
}
