// SecretRedactorTests — what the backup/diagnostics redactor masks and what it must leave alone (ADR 0029 §3).
import FlowEngine
import FlowFormat
import Testing

@Suite("SecretRedactor")
struct SecretRedactorTests {
    static let hexToken = "fake-token-0123456789abcdef0123456789abcdef"
    static let base64Key = "FAKEkey0123456789abcdefGHIJKLmnopqrstUVWX"
    let mask = SecretRedactor.mask

    // MARK: - Masked

    @Test func bearerToken() {
        #expect(SecretRedactor
            .redact("Authorization header Bearer abc.def-123") == "Authorization header Bearer \(mask)")
        #expect(SecretRedactor.redact("bearer xyz") == "bearer \(mask)")
    }

    @Test func basicCredentials() {
        #expect(SecretRedactor.redact("Basic ZmFrZTpmYWtl") == "Basic \(mask)")
    }

    @Test func longHexRun() {
        #expect(SecretRedactor.redact(Self.hexToken) == "fake-token-\(mask)")
        #expect(SecretRedactor.redact("sha 0123456789abcdef0123456789abcdef0123 end") == "sha \(mask) end")
    }

    @Test func longBase64Run() {
        #expect(SecretRedactor.redact("key \(Self.base64Key)==") == "key \(mask)")
    }

    @Test func jwtPartsAreMaskedSeparately() {
        let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkZha2UifQ.c2lnbmF0dXJl"
        let redacted = SecretRedactor.redact(jwt)
        #expect(!redacted.contains("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"))
        #expect(!redacted.contains("eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkZha2UifQ"))
    }

    @Test(arguments: [
        "secret", "client_secret", "Token", "access_token", "password", "db_passwd", "api_key", "APIKEY",
        "Authorization", "X-Sereno-Secret",
    ])
    func sensitiveKeyValuesAreMasked(key: String) {
        let redacted = SecretRedactor.redact(.object([key: "hunter2", "other": "hunter2"]))
        #expect(redacted == .object([key: .string(mask), "other": "hunter2"]))
    }

    @Test func nonSensitiveKeysAreNotMasked() {
        for key in ["name", "authorization_mode_hint", "url", "secretary"] where !SecretRedactor.isSensitiveKey(key) {
            #expect(SecretRedactor.redact(.object([key: "plain"])) == .object([key: "plain"]))
        }
        #expect(SecretRedactor.isSensitiveKey("secretary"), "contains 'secret': conservative by design")
        #expect(!SecretRedactor.isSensitiveKey("authorization_mode_hint"))
    }

    @Test func nestedSensitiveValuesAndNumbersAreMasked() {
        let value: JSONValue = ["headers": ["Authorization": "Basic Zm9v", "Accept": "json"], "pin": ["password": 1234]]
        let expected: JSONValue = [
            "headers": ["Authorization": .string(mask), "Accept": "json"],
            "pin": ["password": .string(mask)],
        ]
        #expect(SecretRedactor.redact(value) == expected)
    }

    @Test func keyValueInFreeText() {
        #expect(SecretRedactor.redact("connect password=hunter2 ok") == "connect password=\(mask) ok")
        #expect(SecretRedactor.redact(#"{"api_key": "abc123"}"#) == #"{"api_key": "\#(mask)"}"#)
        #expect(SecretRedactor.redact("X-Sereno-Secret: s3cr3t") == "X-Sereno-Secret: \(mask)")
    }

    @Test func tokensInsideArraysAndStringsAnywhere() {
        let value: JSONValue = ["body": [.string("Bearer abc"), .string(Self.hexToken)]]
        #expect(SecretRedactor.redact(value) == ["body": [.string("Bearer \(mask)"), .string("fake-token-\(mask)")]])
    }

    // MARK: - Left alone

    @Test(arguments: [
        "$device.living_room_lamp",
        "evening_motion_lights_for_the_living_room_downstairs",
        "2026-09-30T12:00:00.123Z",
        "6C1E2A7B-4F3D-4C8A-9E21-000000000003",
        "6c1e2a7b-4f3d-4c8a-9e21-000000000003",
        "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000003:0000008A-0000-1000-8000-0026BB765291",
        "https://example.com/api/v1/devices/living-room/lamp?state=on",
        "/Users/someone/Library/Containers/com.example.sereno/Data",
        "{{ credentials.pushover_token }}",
        "The basic idea works",
        "",
    ])
    func untouched(text: String) {
        #expect(SecretRedactor.redact(text) == text)
    }

    @Test func templateReferencesSurviveUnderSensitiveKeys() {
        let value: JSONValue = [
            "Authorization": "Bearer {{ credentials.api }}",
            "token": "{{ credentials.pushover }}",
            "secret": "$credential:hook",
        ]
        #expect(SecretRedactor.redact(value) == value)
    }

    @Test func templateLiteralTextIsStillRedacted() {
        #expect(SecretRedactor.redact("Bearer abc {{ credentials.x }}") == "Bearer \(mask) {{ credentials.x }}")
    }

    @Test func referenceNamesSurviveUnderSensitiveKeys() {
        let redactor = SecretRedactor(referenceNames: ["hook_secret"])
        #expect(redactor.redact(.object(["secret": "hook_secret"])) == .object(["secret": "hook_secret"]))
        #expect(redactor.redact(.object(["secret": "other"])) == .object(["secret": .string(mask)]))
    }

    @Test func deviceRefsSurviveUnderSensitiveKeys() {
        #expect(SecretRedactor.redact(.object(["token_reader": "$device.reader"])) == .object([
            "token_reader": "$device.reader",
        ]))
    }

    @Test func scalarsAndEmptyStringsUnderSensitiveKeys() {
        let value: JSONValue = ["token": "", "secret": nil, "password": false]
        #expect(SecretRedactor.redact(value) == value)
    }

    @Test func redactionIsIdempotent() {
        let once = SecretRedactor.redact("Bearer abc password=x \(Self.hexToken)")
        #expect(SecretRedactor.redact(once) == once)
    }

    @Test func numbersAndBoolsOutsideSensitiveKeysAreUntouched() {
        let value: JSONValue = ["count": 3, "on": true, "nothing": nil]
        #expect(SecretRedactor.redact(value) == value)
    }
}
