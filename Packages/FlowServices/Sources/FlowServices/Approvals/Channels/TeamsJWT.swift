// TeamsJWT — the Bot Framework bearer token check of `POST /approvals/teams` as pure functions (ADR 0040 §4(d), §8):
// a small JWT parser of its own (base64url, three parts, `alg` must be `RS256`, no library), the claims check (issuer
// `https://api.botframework.com`, audience the bot's Microsoft App ID, `exp` / `nbf` with 5 minutes of skew, the
// `serviceUrl` claim equal to the activity's) and the RS256 signature over Security.framework
// (`SecKeyVerifySignature`, PKCS#1 v1.5 SHA-256) with a key built from a JWKS entry's `n` and `e`.

import FlowEngine
import Foundation
import Security

/// Why a Teams request's bearer token was refused. Every case is answered `401`.
public enum TeamsJWTFailure: Error, Sendable, Hashable {
    /// No `Authorization: Bearer …` header.
    case missingToken
    /// Not three base64url parts of JSON objects.
    case malformed
    /// The header's `alg` is not `RS256`, or it names no `kid`.
    case unsupportedAlgorithm
    /// No key in the Bot Framework's key set has the token's `kid` (after the refresh it allows).
    case unknownKey
    /// The key set could not be fetched.
    case keysUnavailable
    /// The signature does not match the header and claims.
    case badSignature
    /// `iss` is not `https://api.botframework.com`.
    case badIssuer
    /// `aud` is not the App ID of an enabled Teams channel.
    case badAudience
    /// `exp` passed (or is missing), or `nbf` is still ahead, beyond the skew.
    case expired
    /// The `serviceUrl` claim is missing or differs from the activity's `serviceUrl`.
    case serviceURLMismatch
    /// The key is not endorsed for the activity's channel (`msteams`).
    case notEndorsed
}

/// A parsed, not yet verified, JWT.
public struct TeamsJWT: Sendable, Hashable {
    /// The Bot Framework's issuer.
    public static let issuer = "https://api.botframework.com"
    /// "industry-standard clock-skew is 5 minutes" (Bot Framework authentication docs).
    public static let skew: TimeInterval = 300

    public var header: JSONValue
    public var claims: JSONValue
    /// `<header>.<payload>` as received: the bytes the signature covers.
    public var signingInput: Data
    public var signature: Data

    /// The header's key id.
    public var keyID: String? {
        header["kid"]?.stringValue
    }

    /// Parses `token`; checks the shape and that `alg` is `RS256` with a `kid`, nothing else.
    public static func parse(_ token: String) -> Result<TeamsJWT, TeamsJWTFailure> {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let headerData = TeamsBase64URL.decode(String(parts[0])),
              let claimsData = TeamsBase64URL.decode(String(parts[1])),
              let signature = TeamsBase64URL.decode(String(parts[2])), !signature.isEmpty,
              let header = try? JSONDecoder().decode(JSONValue.self, from: headerData), header.objectValue != nil,
              let claims = try? JSONDecoder().decode(JSONValue.self, from: claimsData), claims.objectValue != nil
        else { return .failure(.malformed) }
        guard header["alg"]?.stringValue == "RS256", let kid = header["kid"]?.stringValue, !kid.isEmpty else {
            return .failure(.unsupportedAlgorithm)
        }
        return .success(TeamsJWT(
            header: header, claims: claims, signingInput: Data("\(parts[0]).\(parts[1])".utf8), signature: signature
        ))
    }

    /// The token from an `Authorization` header value (`Bearer <jwt>`, the scheme case-insensitive).
    public static func bearer(_ authorization: String?) -> String? {
        guard let authorization else { return nil }
        let parts = authorization.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        let token = parts[1].trimmingCharacters(in: .whitespaces)
        return token.isEmpty ? nil : token
    }

    /// Verifies the RS256 signature with `key`.
    public func verifySignature(with key: SecKey) -> Bool {
        SecKeyVerifySignature(
            key, .rsaSignatureMessagePKCS1v15SHA256, signingInput as CFData, signature as CFData, nil
        )
    }

    /// Checks issuer, expiry and `serviceUrl`, and returns the audience when it is one of `audiences`.
    public func checkClaims(
        audiences: Set<String>,
        serviceURL: String?,
        now: Date
    ) -> Result<String, TeamsJWTFailure> {
        guard claims["iss"]?.stringValue == Self.issuer else { return .failure(.badIssuer) }
        let audience: String? = if let single = claims["aud"]?.stringValue {
            audiences.contains(single) ? single : nil
        } else {
            claims["aud"]?.arrayValue?.compactMap(\.stringValue).first { audiences.contains($0) }
        }
        guard let audience else { return .failure(.badAudience) }
        let time = now.timeIntervalSince1970
        guard let exp = claims["exp"]?.doubleValue, time <= exp + Self.skew else { return .failure(.expired) }
        if let nbf = claims["nbf"]?.doubleValue, time < nbf - Self.skew {
            return .failure(.expired)
        }
        // Microsoft's docs call the claim `serviceUrl`; tokens seen in the wild spell it `serviceurl`.
        let claimed = (claims["serviceUrl"] ?? claims["serviceurl"])?.stringValue
        guard let claimed, let serviceURL, Self.sameServiceURL(claimed, serviceURL) else {
            return .failure(.serviceURLMismatch)
        }
        return .success(audience)
    }

    /// Two service URLs are the same when they match ignoring one trailing `/` and the case of scheme and host.
    static func sameServiceURL(_ lhs: String, _ rhs: String) -> Bool {
        func normal(_ text: String) -> String {
            var value = text.hasSuffix("/") ? String(text.dropLast()) : text
            if let range = value.range(of: "://") {
                let schemeEnd = range.upperBound
                let hostEnd = value[schemeEnd...].firstIndex(of: "/") ?? value.endIndex
                value = value[..<hostEnd].lowercased() + value[hostEnd...]
            }
            return value
        }
        return !lhs.isEmpty && normal(lhs) == normal(rhs)
    }
}

/// One RSA signing key of the Bot Framework's key set (a JWKS entry).
public struct TeamsJWK: Sendable, Hashable {
    public var keyID: String
    /// The modulus and exponent, big-endian, as the JWKS's base64url `n` and `e` decode.
    public var modulus: Data
    public var exponent: Data
    /// The channels the key is endorsed for (`msteams`, …); empty when the entry names none.
    public var endorsements: [String]

    public init(keyID: String, modulus: Data, exponent: Data, endorsements: [String] = []) {
        self.keyID = keyID
        self.modulus = modulus
        self.exponent = exponent
        self.endorsements = endorsements
    }

    /// The RSA keys of a JWKS document (`{"keys": [...]}`); other key types and malformed entries are skipped.
    public static func keySet(_ document: JSONValue) -> [TeamsJWK] {
        (document["keys"]?.arrayValue ?? []).compactMap { entry in
            guard entry["kty"]?.stringValue == "RSA",
                  let kid = entry["kid"]?.stringValue, !kid.isEmpty,
                  let modulus = entry["n"]?.stringValue.flatMap(TeamsBase64URL.decode), !modulus.isEmpty,
                  let exponent = entry["e"]?.stringValue.flatMap(TeamsBase64URL.decode), !exponent.isEmpty
            else { return nil }
            if let use = entry["use"]?.stringValue, use != "sig" {
                return nil
            }
            let endorsements = entry["endorsements"]?.arrayValue?.compactMap(\.stringValue) ?? []
            return TeamsJWK(keyID: kid, modulus: modulus, exponent: exponent, endorsements: endorsements)
        }
    }

    /// Whether the key may sign for `channelID` (Bot Framework docs: the key's endorsements must include the
    /// activity's `channelId`). A key with no endorsements, or an activity with no channel id, passes.
    public func isEndorsed(for channelID: String?) -> Bool {
        guard let channelID, !channelID.isEmpty, !endorsements.isEmpty else { return true }
        return endorsements.contains(channelID)
    }

    /// The key as a Security.framework public key (PKCS#1 `RSAPublicKey` DER of `n` and `e`); `nil` if refused.
    public func secKey() -> SecKey? {
        let der = TeamsDER.sequence([TeamsDER.integer(modulus), TeamsDER.integer(exponent)])
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: modulusBits,
        ]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }

    private var modulusBits: Int {
        let trimmed = modulus.drop { $0 == 0 }
        return trimmed.count * 8
    }
}

/// base64url without padding (RFC 4648 §5), as JWTs use it.
public enum TeamsBase64URL {
    public static func decode(_ text: String) -> Data? {
        guard text.utf8.allSatisfy({ byte in
            (0x41 ... 0x5A).contains(byte) || (0x61 ... 0x7A).contains(byte) || (0x30 ... 0x39).contains(byte) ||
                byte == 0x2D || byte == 0x5F || byte == 0x3D
        }) else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 = base64.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        let remainder = base64.count % 4
        guard remainder != 1 else { return nil }
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }

    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Just enough DER to wrap an RSA public key.
enum TeamsDER {
    static func integer(_ bytes: Data) -> Data {
        var value = Data(bytes.drop { $0 == 0 })
        if value.isEmpty {
            value = Data([0])
        }
        if let first = value.first, first & 0x80 != 0 {
            value.insert(0, at: 0)
        }
        return element(tag: 0x02, value)
    }

    static func sequence(_ elements: [Data]) -> Data {
        element(tag: 0x30, elements.reduce(Data(), +))
    }

    static func element(tag: UInt8, _ value: Data) -> Data {
        var out = Data([tag])
        out.append(length(value.count))
        out.append(value)
        return out
    }

    static func length(_ count: Int) -> Data {
        guard count >= 0x80 else { return Data([UInt8(count)]) }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
}
