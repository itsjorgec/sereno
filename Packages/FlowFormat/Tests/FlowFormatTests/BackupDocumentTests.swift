// BackupDocumentTests — the `sereno.backup` envelope (ADR 0029 §2).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("BackupDocument")
struct BackupDocumentTests {
    static let exportedAt = Date(timeIntervalSince1970: 1_790_769_600) // 2026-09-30T12:00:00Z

    static func sample() -> BackupDocument {
        BackupDocument(
            exportedAt: exportedAt,
            appVersion: "0.1.0 (42)",
            flows: [FlowDocument(
                flow: .init(slug: "porch", name: "Porch"),
                actions: [.init(slug: "start", type: .schedule, name: "Start", config: ["mode": "sunset"])]
            )],
            dashboards: [DashboardDocumentTests.sample()],
            settings: ["retention.days": 30, "webhook.bind_lan": false],
            credentials: [.init(name: "pushover", kind: "api_key", note: "alerts")],
            tables: [.init(
                name: "readings",
                columns: [.init(name: "temp", type: "number")],
                rows: [["id": 1, "data": ["temp": 21.5]]]
            )]
        )
    }

    @Test func roundTrips() throws {
        let original = Self.sample()
        let decoded = try BackupDocument.decode(BackupDocument.encode(original))
        #expect(decoded == original)
    }

    @Test func encodesSnakeCaseEnvelopeAndISODate() throws {
        let text = try #require(String(data: BackupDocument.encode(Self.sample()), encoding: .utf8))
        #expect(text.contains("\"format\" : \"sereno.backup\""))
        #expect(text.contains("\"format_version\" : 5"))
        #expect(text.contains("\"exported_at\" : \"2026-09-30T12:00:00Z\""))
        #expect(text.contains("\"app_version\" : \"0.1.0 (42)\""))
        #expect(text.hasSuffix("\n"))
        let object = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
        #expect(Set(object.keys) == [
            "format", "format_version", "exported_at", "app_version", "flows", "dashboards", "capability_aliases",
            "approval_channels", "homes", "flow_homes", "dashboard_homes", "settings", "credentials", "tables",
        ])
    }

    /// ADR 0037 §6: version 3 carries the aliases; versions 1 and 2 (no `capability_aliases` key) still read.
    @Test(arguments: [1, 2, 3])
    func olderBackupsStillRead(version: Int) throws {
        var document = Self.sample()
        document.formatVersion = version
        var object = try JSONDecoder().decode(JSONValue.self, from: BackupDocument.encode(document)).objectValue ?? [:]
        object["capability_aliases"] = nil
        object["approval_channels"] = nil
        if version == 1 {
            object["dashboards"] = nil
        }
        let decoded = try BackupDocument.decode(JSONCoding.encoder.encode(JSONValue.object(object)))
        #expect(decoded.formatVersion == version)
        #expect(decoded.capabilityAliases.isEmpty)
        #expect(decoded.approvalChannels.isEmpty)
        #expect(decoded.flows == document.flows)
    }

    /// ADR 0040 §9: version 4 carries channel rows (names and ids, no secret); there is no pending-approvals key.
    @Test func versionFourCarriesApprovalChannels() throws {
        var document = Self.sample()
        document.approvalChannels = [
            .init(slug: "mac", kind: "mac", name: "This Mac"),
            .init(slug: "slack_home", kind: "slack", name: "Home Slack", enabled: false, config: [
                "bot_token": "slack_approvals", "signing_secret": "slack_approvals_signing",
                "channel_id": "C0123ABCD", "responders": ["U0123ABCD"],
            ]),
        ]
        let data = try BackupDocument.encode(document)
        #expect(try BackupDocument.decode(data) == document)
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(text.contains("\"approval_channels\""))
        #expect(!text.contains("pending_approvals"))
    }

    @Test func versionThreeCarriesAliasesAndDropsWritable() throws {
        var document = Self.sample()
        document.capabilityAliases = CapabilityAliasesDocumentTests.sample().aliases
        let data = try BackupDocument.encode(document)
        #expect(try BackupDocument.decode(data) == document)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(!text.contains("\"writable\" : true"))
        let tampered = text.replacingOccurrences(of: "\"writable\" : false", with: "\"writable\" : true")
        #expect(try BackupDocument.decode(Data(tampered.utf8)) == document)
    }

    /// D-127: each dashboard keeps its own `sereno.dashboard` envelope inside the backup.
    @Test func dashboardsKeepTheirEnvelope() throws {
        let object = try JSONDecoder().decode(JSONValue.self, from: BackupDocument.encode(Self.sample()))
        guard case let .array(dashboards)? = object.objectValue?["dashboards"],
              let first = dashboards.first?.objectValue
        else {
            Issue.record("no dashboards array")
            return
        }
        #expect(dashboards.count == 1)
        #expect(first["format"] == .string(DashboardDocument.formatIdentifier))
        #expect(first["dashboard"]?.objectValue?["slug"] == .string("home"))
    }

    /// A backup written before D-127 (version 1, no `dashboards` key) still reads, with no dashboards.
    @Test func versionOneBackupStillReads() throws {
        var document = Self.sample()
        document.formatVersion = 1
        var object = try JSONDecoder().decode(JSONValue.self, from: BackupDocument.encode(document)).objectValue ?? [:]
        object["dashboards"] = nil
        let decoded = try BackupDocument.decode(JSONCoding.encoder.encode(JSONValue.object(object)))
        #expect(decoded.formatVersion == 1)
        #expect(decoded.dashboards.isEmpty)
        #expect(decoded.flows == document.flows)
        #expect(decoded.tables == document.tables)
    }

    @Test func rejectsANestedDashboardOfAnotherFormat() throws {
        var document = Self.sample()
        document.dashboards[0].format = "sereno.flow"
        let data = try BackupDocument.encode(document)
        #expect {
            try BackupDocument.decode(data)
        } throws: { error in
            guard case let BackupDocumentError.malformedJSON(message) = error else { return false }
            return message.contains("dashboards[0]")
        }
    }

    @Test func encodingIsDeterministic() throws {
        #expect(try BackupDocument.encode(Self.sample()) == BackupDocument.encode(Self.sample()))
    }

    @Test func rejectsWrongFormat() throws {
        var document = Self.sample()
        document.format = "sereno.flow"
        let data = try BackupDocument.encode(document)
        #expect(throws: BackupDocumentError.wrongFormat(found: "sereno.flow")) {
            try BackupDocument.decode(data)
        }
    }

    @Test func rejectsUnknownVersion() throws {
        var document = Self.sample()
        document.formatVersion = 6
        let data = try BackupDocument.encode(document)
        #expect(throws: BackupDocumentError.unsupportedVersion(found: 6)) {
            try BackupDocument.decode(data)
        }
    }

    @Test func rejectsMalformedJSON() {
        #expect {
            try BackupDocument.decode(Data("{ not json".utf8))
        } throws: { error in
            if case BackupDocumentError.malformedJSON = error {
                true
            } else {
                false
            }
        }
    }

    @Test func aFlowDocumentIsNotABackup() throws {
        let flow = try FlowFormat.encode(Self.sample().flows[0])
        #expect(throws: (any Error).self) {
            try BackupDocument.decode(flow)
        }
    }

    @Test func credentialEntriesCarryNoValueField() throws {
        let data = try JSONCoding.encoder.encode(BackupDocument.CredentialEntry(name: "a", kind: "bearer"))
        let object = try JSONDecoder().decode(JSONValue.self, from: data).objectValue ?? [:]
        #expect(Set(object.keys) == ["name", "kind"])
    }
}
