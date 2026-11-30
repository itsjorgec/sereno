// TeamsJWTTests — the Teams bearer token check (ADR 0040 §4(d)) with an RSA key pair generated in the test: base64url,
// the JWT shape, RS256 over Security.framework from a JWKS `n` / `e`, and each claim (issuer, audience, expiry and
// not-before with 5 minutes of skew, `serviceUrl`). Also `TeamsFixture`, shared by the other Teams tests. Invented
// data only; nothing contacts Microsoft.

import FlowEngine
@testable import FlowServices
import Foundation
import Security
import Testing

/// A generated RSA key pair and helpers to sign Bot Framework-shaped tokens with it.
struct TeamsFixture: Sendable {
    static let now = Date(timeIntervalSince1970: 1_795_000_000)
    static let appID = "00000000-aaaa-4bbb-8ccc-000000000001"
    static let serviceURL = "https://smba.trafficmanager.net/amer/"
    static let kid = "test-key-1"
    static let shared = TeamsFixture()
    static let other = TeamsFixture()

    let privateKeyData: Data
    let modulus: Data
    let exponent: Data

    init() {
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil),
              let privateData = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              let publicKey = SecKeyCopyPublicKey(key),
              let publicDER = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?
        else { preconditionFailure("RSA key generation failed") }
        privateKeyData = privateData
        (modulus, exponent) = Self.rsaComponents(publicDER)
    }

    var privateKey: SecKey {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
        ]
        guard let key = SecKeyCreateWithData(privateKeyData as CFData, attributes as CFDictionary, nil) else {
            preconditionFailure("RSA private key import failed")
        }
        return key
    }

    func jwk(kid: String = TeamsFixture.kid, endorsements: [String] = ["msteams"]) -> JSONValue {
        [
            "kty": "RSA", "use": "sig", "kid": .string(kid),
            "n": .string(TeamsBase64URL.encode(modulus)), "e": .string(TeamsBase64URL.encode(exponent)),
            "endorsements": .array(endorsements.map { .string($0) }),
        ]
    }

    /// The claims Bot Framework sends, overridable.
    static func claims(
        iss: JSONValue = .string(TeamsJWT.issuer),
        aud: JSONValue = .string(appID),
        exp: Date = now.addingTimeInterval(3600),
        nbf: Date? = now.addingTimeInterval(-60),
        serviceURL: JSONValue? = .string(serviceURL)
    ) -> JSONValue {
        var members: [String: JSONValue] = ["iss": iss, "aud": aud, "exp": .number(exp.timeIntervalSince1970)]
        if let nbf {
            members["nbf"] = .number(nbf.timeIntervalSince1970)
        }
        if let serviceURL {
            members["serviceurl"] = serviceURL
        }
        return .object(members)
    }

    func token(claims: JSONValue = TeamsFixture.claims(), kid: String = TeamsFixture.kid, alg: String = "RS256")
        -> String
    {
        let header: JSONValue = ["alg": .string(alg), "kid": .string(kid), "typ": "JWT"]
        let input = TeamsBase64URL.encode(HTTPResponseWriter.encode(header)) + "." +
            TeamsBase64URL.encode(HTTPResponseWriter.encode(claims))
        guard let signature = SecKeyCreateSignature(
            privateKey, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, nil
        ) as Data? else { preconditionFailure("RSA signing failed") }
        return input + "." + TeamsBase64URL.encode(signature)
    }

    /// `n` and `e` from a PKCS#1 `RSAPublicKey` DER.
    static func rsaComponents(_ der: Data) -> (Data, Data) {
        var bytes = [UInt8](der)[...]
        func readLength() -> Int {
            let first = bytes.removeFirst()
            guard first & 0x80 != 0 else { return Int(first) }
            var length = 0
            for _ in 0 ..< Int(first & 0x7F) {
                length = length << 8 | Int(bytes.removeFirst())
            }
            return length
        }
        func readInteger() -> Data {
            #expect(bytes.removeFirst() == 0x02)
            let length = readLength()
            let value = Data(bytes.prefix(length))
            bytes = bytes.dropFirst(length)
            return value
        }
        #expect(bytes.removeFirst() == 0x30)
        _ = readLength()
        return (readInteger(), readInteger())
    }
}

@Suite("Teams JWT (ADR 0040 §4(d))")
struct TeamsJWTTests {
    let fixture = TeamsFixture.shared

    var key: TeamsJWK {
        TeamsJWK.keySet(["keys": [fixture.jwk()]])[0]
    }

    func check(
        _ token: String,
        audiences: Set<String> = [TeamsFixture.appID],
        serviceURL: String? = TeamsFixture.serviceURL,
        now: Date = TeamsFixture.now
    )
        -> Result<String, TeamsJWTFailure>
    {
        guard case let .success(jwt) = TeamsJWT.parse(token) else { return .failure(.malformed) }
        guard let secKey = key.secKey(), jwt.verifySignature(with: secKey) else { return .failure(.badSignature) }
        return jwt.checkClaims(audiences: audiences, serviceURL: serviceURL, now: now)
    }

    @Test("base64url round-trips without padding and refuses other alphabets")
    func base64url() {
        for length in 0 ..< 8 {
            let data = Data((0 ..< length).map { UInt8(truncatingIfNeeded: $0 * 37 + 250) })
            let text = TeamsBase64URL.encode(data)
            #expect(!text.contains("=") && !text.contains("+") && !text.contains("/"))
            #expect(TeamsBase64URL.decode(text) == data)
        }
        #expect(TeamsBase64URL.decode("ab+c") == nil)
        #expect(TeamsBase64URL.decode("abcde") == nil)
    }

    @Test("Bearer header parsing")
    func bearer() {
        #expect(TeamsJWT.bearer("Bearer abc") == "abc")
        #expect(TeamsJWT.bearer("bearer abc") == "abc")
        #expect(TeamsJWT.bearer("Basic abc") == nil)
        #expect(TeamsJWT.bearer("Bearer ") == nil)
        #expect(TeamsJWT.bearer(nil) == nil)
    }

    @Test("A valid token passes and names its audience")
    func valid() throws {
        #expect(try check(fixture.token()).get() == TeamsFixture.appID)
        let array = TeamsFixture.claims(aud: [.string("other"), .string(TeamsFixture.appID)])
        #expect(try check(fixture.token(claims: array)).get() == TeamsFixture.appID)
    }

    @Test("Shape: three parts of JSON, alg RS256 with a kid")
    func shape() {
        let token = fixture.token()
        let parts = token.split(separator: ".").map(String.init)
        #expect(TeamsJWT.parse(parts[0] + "." + parts[1]) == .failure(.malformed))
        #expect(TeamsJWT.parse("e30.e30.") == .failure(.malformed))
        #expect(TeamsJWT.parse("not json.e30.AAAA") == .failure(.malformed))
        #expect(TeamsJWT.parse(fixture.token(alg: "HS256")) == .failure(.unsupportedAlgorithm))
        #expect(TeamsJWT.parse(fixture.token(alg: "none")) == .failure(.unsupportedAlgorithm))
        #expect(TeamsJWT.parse(fixture.token(kid: "")) == .failure(.unsupportedAlgorithm))
    }

    @Test("A wrong signature fails: another key, altered claims, a flipped byte")
    func signature() throws {
        #expect(check(TeamsFixture.other.token()) == .failure(.badSignature))
        let parts = fixture.token().split(separator: ".").map(String.init)
        let altered = TeamsBase64URL.encode(HTTPResponseWriter.encode(TeamsFixture.claims(aud: "attacker")))
        #expect(check(parts[0] + "." + altered + "." + parts[2]) == .failure(.badSignature))
        var signature = try #require(TeamsBase64URL.decode(parts[2]))
        signature[10] ^= 0x01
        #expect(check(parts[0] + "." + parts[1] + "." + TeamsBase64URL.encode(signature)) == .failure(.badSignature))
    }

    @Test("Issuer and audience")
    func issuerAudience() {
        #expect(check(fixture.token(claims: TeamsFixture.claims(iss: "https://sts.example.test"))) ==
            .failure(.badIssuer))
        #expect(check(fixture.token(claims: TeamsFixture.claims(aud: "someone-else"))) == .failure(.badAudience))
        #expect(check(fixture.token(), audiences: []) == .failure(.badAudience))
    }

    @Test("exp and nbf with five minutes of skew, both edges")
    func expiry() {
        let now = TeamsFixture.now
        let atEdge = TeamsFixture.claims(exp: now.addingTimeInterval(-300))
        #expect(check(fixture.token(claims: atEdge)) == .success(TeamsFixture.appID))
        let past = TeamsFixture.claims(exp: now.addingTimeInterval(-301))
        #expect(check(fixture.token(claims: past)) == .failure(.expired))
        let early = TeamsFixture.claims(nbf: now.addingTimeInterval(301))
        #expect(check(fixture.token(claims: early)) == .failure(.expired))
        let nearlyValid = TeamsFixture.claims(nbf: now.addingTimeInterval(300))
        #expect(check(fixture.token(claims: nearlyValid)) == .success(TeamsFixture.appID))
        let noExp: JSONValue = [
            "iss": .string(TeamsJWT.issuer),
            "aud": .string(TeamsFixture.appID),
            "serviceurl": .string(TeamsFixture.serviceURL),
        ]
        #expect(check(fixture.token(claims: noExp)) == .failure(.expired))
    }

    @Test("serviceUrl claim must match the activity's")
    func serviceURL() {
        #expect(check(fixture.token(), serviceURL: "https://evil.example.test/") == .failure(.serviceURLMismatch))
        #expect(check(fixture.token(), serviceURL: nil) == .failure(.serviceURLMismatch))
        #expect(check(fixture.token(claims: TeamsFixture.claims(serviceURL: nil))) == .failure(.serviceURLMismatch))
        #expect(check(fixture.token(), serviceURL: "HTTPS://SMBA.TRAFFICMANAGER.NET/amer") ==
            .success(TeamsFixture.appID))
        let camel: JSONValue = [
            "iss": .string(TeamsJWT.issuer),
            "aud": .string(TeamsFixture.appID),
            "exp": .number(TeamsFixture.now.timeIntervalSince1970 + 60),
            "serviceUrl": .string(TeamsFixture.serviceURL),
        ]
        #expect(check(fixture.token(claims: camel)) == .success(TeamsFixture.appID))
        #expect(!TeamsJWT.sameServiceURL("https://a.test/x", "https://a.test/X"))
    }

    @Test("JWKS parsing keeps RSA signing keys only; endorsements gate the channel")
    func keySet() {
        let document: JSONValue = ["keys": [
            fixture.jwk(),
            ["kty": "EC", "kid": "ec", "x": "AA", "y": "AA"],
            ["kty": "RSA", "kid": "enc", "use": "enc", "n": "AQAB", "e": "AQAB"],
            ["kty": "RSA", "kid": "broken", "n": "!!", "e": "AQAB"],
        ]]
        let keys = TeamsJWK.keySet(document)
        #expect(keys.map(\.keyID) == [TeamsFixture.kid])
        #expect(keys[0].isEndorsed(for: "msteams"))
        #expect(!keys[0].isEndorsed(for: "webchat"))
        #expect(keys[0].isEndorsed(for: nil))
        #expect(TeamsJWK(keyID: "k", modulus: Data([1]), exponent: Data([1])).isEndorsed(for: "webchat"))
    }

    @Test("DER lengths use the long form above 127 bytes")
    func derLength() {
        #expect(TeamsDER.length(5) == Data([5]))
        #expect(TeamsDER.length(200) == Data([0x81, 200]))
        #expect(TeamsDER.length(257) == Data([0x82, 1, 1]))
        #expect(TeamsDER.integer(Data([0x80])) == Data([0x02, 0x02, 0x00, 0x80]))
        #expect(TeamsDER.integer(Data([0x00, 0x01])) == Data([0x02, 0x01, 0x01]))
    }
}
