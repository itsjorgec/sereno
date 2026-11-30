// ApprovalToken — the one-time token an approval question carries in its buttons (ADR 0040 §3 "The token").

import CryptoKit
import Foundation

/// Mints, hashes and compares approval tokens (ADR 0040 §3).
///
/// A token is 32 bytes from `SystemRandomNumberGenerator`, base64url without padding (43 characters, the shape of
/// `WebhookEvent.generateSecret()` and the MCP token). It exists in plaintext only inside the vendor message's
/// button value (or the Mac notification's `userInfo`); the database keeps ``hash(_:)``, and an answer is matched by
/// hash in constant time. A token is never logged, put in an event, an error message or a document.
public enum ApprovalToken {
    /// Characters in a token.
    public static let length = 43

    /// A fresh token.
    public static func generate() -> String {
        WebhookEvent.generateSecret()
    }

    /// SHA-256 of the token's UTF-8 bytes: the 32 bytes `pending_approvals.token_hash` holds.
    public static func hash(_ token: String) -> Data {
        Data(SHA256.hash(data: Data(token.utf8)))
    }

    /// Whether `token` has the shape ``generate()`` produces: 43 base64url characters. Anything else is answered as
    /// an unknown token without touching the store.
    public static func isWellFormed(_ token: String) -> Bool {
        token.utf8.count == length && token.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"),
                 UInt8(ascii: "0") ... UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"): true
            default: false
            }
        }
    }

    /// Constant-time equality of two byte strings (the webhook's comparison).
    static func constantTimeEquals(_ lhs: Data, _ rhs: Data) -> Bool {
        WebhookEvent.constantTimeEquals(Array(lhs), Array(rhs))
    }
}
