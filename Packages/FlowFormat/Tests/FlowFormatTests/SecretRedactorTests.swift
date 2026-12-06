// SecretRedactorTests — what the backup/diagnostics redactor masks and what it must leave alone (ADR 0029 §3).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("SecretRedactor", .timeLimit(.minutes(1)))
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

    // MARK: - Documents

    @Test func flowDocumentConfigsAndNotesAreRedactedStructureKept() {
        let document = FlowDocument(
            flow: .init(slug: "call", name: "Call", description: "uses Bearer abc"),
            actions: [.init(
                slug: "http", type: .httpRequest, name: "HTTP",
                config: ["url": "https://example.com", "headers": ["Authorization": "Basic Zm9v"]],
                notes: "token=xyz"
            )],
            deviceRefs: ["token_reader": .init(type: "sensor", capabilities: [], hint: "Hall")]
        )
        let redacted = SecretRedactor().redact(document)
        #expect(redacted.flow.description == "uses Bearer \(mask)")
        #expect(redacted.actions[0].notes == "token=\(mask)")
        #expect(redacted.actions[0].config["headers"] == ["Authorization": .string(mask)])
        #expect(redacted.actions[0].config["url"] == "https://example.com")
        #expect(redacted.deviceRefs?["token_reader"] != nil, "device_refs keys are structural")
        #expect(redacted.actions[0].slug == "http")
    }

    @Test func backupSettingsNotesAndRowsAreRedacted() {
        let backup = BackupDocument(
            exportedAt: .distantPast, appVersion: "1",
            settings: ["retention.days": 30, "api_token": "abc"],
            credentials: [.init(name: "pushover_token", kind: "api_key", note: "password=hunter2")],
            tables: [.init(name: "tokens", rows: [["data": ["password": "x", "temp": 1]]])]
        )
        let redacted = SecretRedactor().redact(backup)
        #expect(redacted.settings == ["retention.days": 30, "api_token": .string(mask)])
        #expect(redacted.credentials == [.init(name: "pushover_token", kind: "api_key", note: "password=\(mask)")])
        #expect(redacted.tables[0].name == "tokens")
        #expect(redacted.tables[0].rows == [["data": ["password": .string(mask), "temp": 1]]])
    }

    /// D-127: a dashboard's free text goes through the same pass; structure stays.
    @Test func dashboardTextIsRedactedAndStructureKept() {
        let key = "sk_live_" + String(repeating: "aB3x", count: 10)
        var document = DashboardDocumentTests.sample()
        document.dashboard.description = "Bearer abc.def"
        document.dashboard.panels[0].sql = "SELECT '\(key)' FROM user_humidity"
        document.dashboard.panels[0].title = "token=hunter2"
        let redacted = SecretRedactor().redact(document)
        #expect(redacted.dashboard.description == "Bearer \(mask)")
        #expect(!redacted.dashboard.panels[0].sql.contains(key))
        #expect(redacted.dashboard.panels[0].sql.hasSuffix("FROM user_humidity"))
        #expect(redacted.dashboard.panels[0].title == "token=\(mask)")
        #expect(redacted.dashboard.id == document.dashboard.id)
        #expect(redacted.dashboard.slug == document.dashboard.slug)
        #expect(redacted.dashboard.panels.map(\.frame) == document.dashboard.panels.map(\.frame))
        #expect(redacted.dashboard.timeRange == document.dashboard.timeRange)
        #expect(SecretRedactor().redact(DashboardDocumentTests.sample()) == DashboardDocumentTests.sample())
    }

    @Test func backupDashboardsAreRedacted() {
        var dashboard = DashboardDocumentTests.sample()
        dashboard.dashboard.name = "password: hunter2"
        let backup = BackupDocument(exportedAt: .distantPast, appVersion: "1", dashboards: [dashboard])
        #expect(SecretRedactor().redact(backup).dashboards[0].dashboard.name == "password: \(mask)")
    }

    /// ADR 0037 §6: alias names, units and list labels pass through the redactor, alone and in a backup.
    @Test func aliasTextIsRedactedAndStructureKept() {
        let token = "aB3dE6gH9jK2mN5pQ8sT1vXz"
        let alias = CapabilityAliasesDocument.Alias(
            characteristic: "A0000001-0000-4000-8000-00000000AA01", name: "Label \(token)", unit: "W",
            kind: .list(["1": "Mode \(token)"]), treatAs: nil, hidden: true
        )
        let redacted = SecretRedactor().redact(CapabilityAliasesDocument(aliases: [alias]))
        #expect(redacted.aliases[0].name == "Label \(mask)")
        #expect(redacted.aliases[0].kind == .list(["1": "Mode \(mask)"]))
        #expect(redacted.aliases[0].characteristic == alias.characteristic)
        #expect(redacted.aliases[0].hidden)
        let backup = BackupDocument(exportedAt: .distantPast, appVersion: "1", capabilityAliases: [alias])
        #expect(SecretRedactor().redact(backup).capabilityAliases[0].name == "Label \(mask)")
    }

    /// ADR 0040 §6, §8: a backup's approval channels take the pass too. Credential names (reference names), channel
    /// and user ids and the Discord public key survive; a secret typed into a channel's config or name does not.
    @Test func backupApprovalChannelsAreRedacted() {
        let publicKey = String(repeating: "0123456789abcdef", count: 4)
        let pasted = "xoxb-" + String(repeating: "aB3x", count: 8)
        let channels: [BackupDocument.ApprovalChannelEntry] = [
            .init(slug: "slack_home", kind: "slack", name: "Home password=hunter2", config: [
                "bot_token": "slack_approvals", "signing_secret": "slack_approvals_signing",
                "channel_id": "C0123ABCD", "responders": ["U0123ABCD"], "note": .string(pasted),
            ]),
            .init(slug: "discord_home", kind: "discord", name: "Discord", config: [
                "bot_token": "discord_bot", "public_key": .string(publicKey), "channel_id": "123456789012345678",
            ]),
        ]
        let backup = BackupDocument(exportedAt: .distantPast, appVersion: "1", approvalChannels: channels)
        let names: Set = ["slack_approvals", "slack_approvals_signing", "discord_bot"]
        let redacted = SecretRedactor(referenceNames: names).redact(backup).approvalChannels
        #expect(redacted[0].name == "Home password=\(mask)")
        #expect(redacted[0].config["note"] == .string(mask))
        #expect(redacted[0].config["bot_token"] == "slack_approvals")
        #expect(redacted[0].config["signing_secret"] == "slack_approvals_signing")
        #expect(redacted[0].config["channel_id"] == "C0123ABCD")
        #expect(redacted[0].config["responders"] == ["U0123ABCD"])
        #expect(redacted[1] == channels[1])
        #expect(redacted.map(\.slug) == channels.map(\.slug))
    }

    // MARK: - Review fixes (2026-11-15)

    @Test(arguments: [
        "api-key", "X-Api-Key", "apikey", "private_key", "access_key", "secret_key", "credential", "cookie",
        "set-cookie", "Cookie",
    ])
    func moreSensitiveKeys(key: String) {
        #expect(SecretRedactor.isSensitiveKey(key))
        #expect(SecretRedactor().redact(.object([key: "fake-value"])) == .object([key: .string(mask)]))
        #expect(SecretRedactor.redact("\(key): fake-value") == "\(key): \(mask)")
    }

    @Test func tokenSchemeAndUserinfoAndAWSKeyId() {
        #expect(SecretRedactor.redact("sent Token abcdef123456xyz") == "sent Token \(mask)")
        #expect(SecretRedactor.redact("token=abc") == "token=\(mask)")
        #expect(SecretRedactor
            .redact("GET https://admin:hunter2@host.example/x") == "GET https://\(mask)@host.example/x")
        #expect(SecretRedactor.redact("id AKIAIOSFODNN7EXAMPLE end") == "id \(mask) end")
        #expect(SecretRedactor.redact("https://\(mask)@host/") == "https://\(mask)@host/")
    }

    @Test func twentyFourCharMixedRunIsMasked() {
        #expect(SecretRedactor.redact("k aB3dE6gH9jK2mN5pQ8sT1vXz") == "k \(mask)")
    }

    @Test func ordinaryTextIsNotMasked() {
        let samples = [
            "Turn the porch light on when the door opens after sunset",
            "Token expired", "The token is rotated daily",
            "123e4567-e89b-12d3-a456-426614174000", "2026-11-15T10:30:00Z",
            "https://example.com/path", "https://host:8080/x",
        ]
        for sample in samples {
            #expect(SecretRedactor.redact(sample) == sample)
        }
    }

    // MARK: - Pattern edges (the hand-written scanners keep the old patterns' matches)

    @Test func keyValueEdges() {
        #expect(SecretRedactor.redact("my.api-key_v2 = \"abc\"") == "my.api-key_v2 = \"\(mask)\"")
        #expect(SecretRedactor.redact("a=1&ACCESS_KEY=xyz&b=2") == "a=1&ACCESS_KEY=\(mask)&b=2")
        #expect(SecretRedactor.redact("token: \"\"") == "token: \"\"")
        #expect(SecretRedactor.redact("token=$device.lamp") == "token=$device.lamp")
        #expect(SecretRedactor.redact("tokens are nice") == "tokens are nice")
    }

    @Test func userinfoAndSchemeEdges() {
        #expect(SecretRedactor.redact("see 1x+y://u:p@host") == "see 1x+y://\(mask)@host")
        #expect(SecretRedactor.redact("a://b c://d@e") == "a://b c://\(mask)@e")
        #expect(SecretRedactor.redact("mailto:me@example.com") == "mailto:me@example.com")
        #expect(SecretRedactor.redact("xBearer abc") == "xBearer abc")
        #expect(SecretRedactor.redact("(Bearer abc)") == "(Bearer \(mask)")
        #expect(SecretRedactor.redact("Token abcdefghijkl") == "Token \(mask)")
    }

    @Test func nonASCIITextUsesTheSameRules() {
        #expect(SecretRedactor.redact("café password=hunter2 · Bearer abc") == "café password=\(mask) · Bearer \(mask)")
        #expect(SecretRedactor.redact("naïve Token abcdefghijkl") == "naïve Token \(mask)")
        #expect(SecretRedactor.redact("ñBearer abc") == "ñBearer \(mask)")
        #expect(SecretRedactor.redact("über https://u:p@h") == "über https://\(mask)@h")
    }

    // MARK: - Time (linear on long runs; the regex version took 36 s for 8,000 characters)

    @Test func longUnbrokenRunIsFast() {
        let run = String(repeating: "z", count: 200_000)
        let start = ContinuousClock.now
        let result = SecretRedactor.redact(run)
        #expect(ContinuousClock.now - start < PerfBudget.scaled(.seconds(1)))
        #expect(result == run)
        let mixed = String(repeating: "token", count: 40000) + "=" + String(repeating: "x", count: 1000)
        let started = ContinuousClock.now
        #expect(SecretRedactor.redact(mixed).hasSuffix("=\(mask)"))
        #expect(ContinuousClock.now - started < PerfBudget.scaled(.seconds(1)))
    }

    @Test func oneMegabyteValueIsFast() {
        let long = String(repeating: "z", count: 50000)
        let spaced = String(repeating: "word token=x Bearer y ", count: 2000)
        var members: [String: JSONValue] = [:]
        for index in 0 ..< 10 {
            members["blob_\(index)"] = .string(long)
            members["text_\(index)"] = .string(spaced)
            members["list_\(index)"] = .array([.string(long), .string("https://u:p@h/\(long)")])
        }
        let value = JSONValue.object(members)
        #expect(value.description.utf8.count > 1_000_000)
        let start = ContinuousClock.now
        let redacted = SecretRedactor.redact(value)
        #expect(ContinuousClock.now - start < PerfBudget.scaled(.seconds(1)))
        #expect(redacted["blob_0"] == .string(long))
        #expect(redacted["text_0"]?.stringValue?.contains("Bearer \(mask)") == true)
        #expect(redacted["list_0"]?[1]?.stringValue?.hasPrefix("https://\(mask)@h/") == true)
    }
}
