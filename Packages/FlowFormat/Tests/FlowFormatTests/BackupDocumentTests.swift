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
        #expect(text.contains("\"format_version\" : 1"))
        #expect(text.contains("\"exported_at\" : \"2026-09-30T12:00:00Z\""))
        #expect(text.contains("\"app_version\" : \"0.1.0 (42)\""))
        #expect(text.hasSuffix("\n"))
        let object = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
        #expect(Set(object.keys) == [
            "format", "format_version", "exported_at", "app_version", "flows", "settings", "credentials", "tables",
        ])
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
        document.formatVersion = 2
        let data = try BackupDocument.encode(document)
        #expect(throws: BackupDocumentError.unsupportedVersion(found: 2)) {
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
