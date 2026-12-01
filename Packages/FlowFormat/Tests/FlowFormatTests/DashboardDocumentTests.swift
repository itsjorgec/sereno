// DashboardDocumentTests — the `sereno.dashboard` envelope and wire format (ADR 0031 §2).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("DashboardDocument")
struct DashboardDocumentTests {
    static let exportedAt = Date(timeIntervalSince1970: 1_790_769_600) // 2026-09-30T12:00:00Z

    static func panelID(_ number: UInt8) -> UUID {
        UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
    }

    static func sample() -> DashboardDocument {
        .make(
            dashboard: Dashboard(
                id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xAA)),
                slug: "home",
                name: "Home",
                description: "Humidity",
                timeRange: .object(["preset": .string("7d")]),
                panels: [
                    Panel(
                        id: panelID(1), title: "Average", frame: GridFrame(x: 0, y: 0, width: 4, height: 4),
                        options: .stat(StatOptions(unit: "%", decimals: 1)),
                        sql: "SELECT round(avg(value), 1) FROM user_humidity"
                    ),
                    Panel(
                        id: panelID(2), title: "Hourly", frame: GridFrame(x: 4, y: 0, width: 8, height: 4),
                        options: .line(LineOptions(x: "hour", series: ["humidity"])),
                        sql: "SELECT 1", refreshSeconds: nil
                    ),
                ]
            ),
            appVersion: "0.1.0 (42)",
            exportedAt: exportedAt
        )
    }

    /// The wire-format lock: `JSONCoding` pretty printing, sorted keys, trailing newline.
    static let fixture = #"""
    {
      "app_version" : "0.1.0 (42)",
      "dashboard" : {
        "description" : "Humidity",
        "grid" : {
          "columns" : 12
        },
        "id" : "00000000-0000-0000-0000-0000000000AA",
        "name" : "Home",
        "panels" : [
          {
            "h" : 4,
            "id" : "00000000-0000-0000-0000-000000000001",
            "options" : {
              "decimals" : 1,
              "unit" : "%"
            },
            "refresh_seconds" : 60,
            "sql" : "SELECT round(avg(value), 1) FROM user_humidity",
            "title" : "Average",
            "visualization" : "stat",
            "w" : 4,
            "x" : 0,
            "y" : 0
          },
          {
            "h" : 4,
            "id" : "00000000-0000-0000-0000-000000000002",
            "options" : {
              "series" : [
                "humidity"
              ],
              "x" : "hour"
            },
            "refresh_seconds" : null,
            "sql" : "SELECT 1",
            "title" : "Hourly",
            "visualization" : "line",
            "w" : 8,
            "x" : 4,
            "y" : 0
          }
        ],
        "slug" : "home",
        "time_range" : {
          "preset" : "7d"
        }
      },
      "exported_at" : "2026-09-30T12:00:00Z",
      "format" : "sereno.dashboard",
      "format_version" : 2,
      "home_scope" : "all"
    }

    """#

    @Test func encodesTheLockedWireFormat() throws {
        let text = try #require(String(bytes: DashboardDocument.encode(Self.sample()), encoding: .utf8))
        #expect(text == Self.fixture)
    }

    @Test func fixtureRoundTripsByteForByte() throws {
        let decoded = try DashboardDocument.decode(Data(Self.fixture.utf8))
        #expect(decoded == Self.sample())
        #expect(try DashboardDocument.encode(decoded) == Data(Self.fixture.utf8))
    }

    @Test func exportedAtParsesAsISO8601() throws {
        let decoded = try DashboardDocument.decode(Data(Self.fixture.utf8))
        #expect(decoded.exportedAt == Self.exportedAt)
        #expect(decoded.appVersion == "0.1.0 (42)")
    }

    @Test func wrongFormatIsRejected() {
        let json = Self.fixture.replacingOccurrences(of: "sereno.dashboard", with: "sereno.backup")
        #expect(throws: DashboardDocumentError.wrongFormat(found: "sereno.backup")) {
            try DashboardDocument.decode(Data(json.utf8))
        }
    }

    @Test func futureVersionIsRejectedBeforeTheBodyIsRead() {
        let json = #"{"format":"sereno.dashboard","format_version":3,"dashboard":{"shape":"new"}}"#
        #expect(throws: DashboardDocumentError.unsupportedVersion(found: 3)) {
            try DashboardDocument.decode(Data(json.utf8))
        }
        let zero = Self.fixture.replacingOccurrences(of: "\"format_version\" : 2", with: "\"format_version\" : 0")
        #expect(throws: DashboardDocumentError.unsupportedVersion(found: 0)) {
            try DashboardDocument.decode(Data(zero.utf8))
        }
    }

    @Test func garbageIsMalformed() {
        #expect(throws: DashboardDocumentError.self) { try DashboardDocument.decode(Data("nope".utf8)) }
        let json = #"{"format":"sereno.dashboard","format_version":1}"#
        #expect(throws: DashboardDocumentError.self) { try DashboardDocument.decode(Data(json.utf8)) }
    }

    @Test func errorsDescribeThemselves() {
        #expect(DashboardDocumentError.wrongFormat(found: "x").description.contains("sereno.dashboard"))
        #expect(DashboardDocumentError.unsupportedVersion(found: 9).description.contains("1...2"))
        #expect(DashboardDocumentError.malformedJSON("m").description.contains("m"))
    }
}
