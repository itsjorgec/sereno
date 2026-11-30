// ApprovalSignatures — the vendor request checks of the approvals listener, as pure functions over bytes
// (ADR 0040 §4(b), §4(c), §8): Slack's HMAC-SHA256 and Discord's Ed25519. The Slack and Discord inbound handlers call
// these before parsing anything.

import CryptoKit
import Foundation

/// Why a signed vendor request was refused. Every case is answered `401` and nothing in the body is parsed.
public enum ApprovalSignatureFailure: Error, Sendable, Hashable {
    /// A signature or timestamp header is absent.
    case missingHeader
    /// The timestamp is not a whole number of seconds.
    case malformedTimestamp
    /// The timestamp is more than ``ApprovalSignatureWindow/seconds`` from the Mac's clock.
    case stale
    /// The signature does not have the vendor's shape (`v0=` + 64 hex; 128 hex) or the key is unusable.
    case malformedSignature
    /// The signature does not match the bytes.
    case mismatch
}

/// The replay window every vendor timestamp must fall in (ADR 0040 §4: 300 s, Slack's "five minutes").
public enum ApprovalSignatureWindow {
    public static let seconds: TimeInterval = 300

    /// Parses `timestamp` (whole seconds since 1970) and checks it is within ``seconds`` of `now`, both edges
    /// included.
    static func check(_ timestamp: String?, now: Date) -> Result<String, ApprovalSignatureFailure> {
        guard let timestamp else { return .failure(.missingHeader) }
        guard !timestamp.isEmpty, timestamp.utf8.allSatisfy({ (0x30 ... 0x39).contains($0) }),
              let value = Double(timestamp)
        else { return .failure(.malformedTimestamp) }
        guard abs(now.timeIntervalSince1970 - value) <= seconds else { return .failure(.stale) }
        return .success(timestamp)
    }
}

/// Slack's request signature (ADR 0040 §4(b)): `X-Slack-Signature` must equal, in constant time,
/// `v0=` + hex(HMAC-SHA256(signing secret, `v0:<X-Slack-Request-Timestamp>:<raw body>`)), and the timestamp must be
/// within 300 s of the Mac's clock.
public enum SlackSignature {
    /// The `v0=…` signature of `body` at `timestamp` under `secret` — what Slack sends (also what tests sign with).
    public static func signature(secret: String, timestamp: String, body: Data) -> String {
        var message = Data("v0:\(timestamp):".utf8)
        message.append(body)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data(secret.utf8)))
        return "v0=" + Data(mac).hexString
    }

    /// Checks one request. `signature` and `timestamp` are the header values as received (`nil` when absent).
    public static func verify(
        signature: String?,
        timestamp: String?,
        body: Data,
        secret: String,
        now: Date
    ) -> Result<Void, ApprovalSignatureFailure> {
        guard let signature else { return .failure(.missingHeader) }
        let stamp: String
        switch ApprovalSignatureWindow.check(timestamp, now: now) {
        case let .success(value): stamp = value
        case let .failure(failure): return .failure(failure)
        }
        guard signature.hasPrefix("v0="), signature.utf8.count == 67 else { return .failure(.malformedSignature) }
        let expected = Self.signature(secret: secret, timestamp: stamp, body: body)
        guard WebhookEvent.constantTimeEquals(Array(signature.lowercased().utf8), Array(expected.utf8)) else {
            return .failure(.mismatch)
        }
        return .success(())
    }
}

/// Discord's interaction signature (ADR 0040 §4(c)): `X-Signature-Ed25519` (128 hex) over the
/// `X-Signature-Timestamp` value followed by the raw body, valid against the application's Ed25519 public key
/// (64 hex), and the timestamp within 300 s (Sereno's rule; Discord states no window).
public enum DiscordSignature {
    /// Checks one request. `signature` and `timestamp` are the header values as received (`nil` when absent);
    /// `publicKey` is the channel's 64-hex-character key.
    public static func verify(
        signature: String?,
        timestamp: String?,
        body: Data,
        publicKey: String,
        now: Date
    ) -> Result<Void, ApprovalSignatureFailure> {
        guard let signature else { return .failure(.missingHeader) }
        let stamp: String
        switch ApprovalSignatureWindow.check(timestamp, now: now) {
        case let .success(value): stamp = value
        case let .failure(failure): return .failure(failure)
        }
        guard let signatureBytes = Data(hex: signature), signatureBytes.count == 64,
              let keyBytes = Data(hex: publicKey), keyBytes.count == 32,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyBytes)
        else { return .failure(.malformedSignature) }
        var message = Data(stamp.utf8)
        message.append(body)
        return key.isValidSignature(signatureBytes, for: message) ? .success(()) : .failure(.mismatch)
    }

    /// Whether `text` is a usable Ed25519 public key: 64 hex characters (D-146 "A public key is 64 characters").
    public static func isValidPublicKey(_ text: String) -> Bool {
        guard let bytes = Data(hex: text), bytes.count == 32 else { return false }
        return (try? Curve25519.Signing.PublicKey(rawRepresentation: bytes)) != nil
    }
}

extension Data {
    /// Lower-case hex.
    var hexString: String {
        map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    /// Bytes from an even-length hex string (either case); `nil` for anything else.
    init?(hex: String) {
        let scalars = Array(hex.utf8)
        guard scalars.count.isMultiple(of: 2) else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(scalars.count / 2)
        var index = 0
        while index < scalars.count {
            guard let high = Self.nibble(scalars[index]), let low = Self.nibble(scalars[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
            index += 2
        }
        self.init(bytes)
    }

    private static func nibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30 ... 0x39: byte - 0x30
        case 0x61 ... 0x66: byte - 0x61 + 10
        case 0x41 ... 0x46: byte - 0x41 + 10
        default: nil
        }
    }
}
