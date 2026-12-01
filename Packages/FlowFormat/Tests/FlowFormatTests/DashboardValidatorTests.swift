// DashboardValidatorTests — envelope, raw-JSON and model checks (ADR 0031 §2).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("DashboardValidator")
struct DashboardValidatorTests {
    static func validate(_ json: String) -> DashboardValidation {
        DashboardValidator.validate(data: Data(json.utf8))
    }

    static func document(
        slug: String = "home",
        panels: [String] = [panel(1, x: 0, y: 0)],
        topExtra: String = "",
        dashboardExtra: String = "",
        exportedAt: String = "2026-09-30T12:00:00Z"
    ) -> String {
        """
        {"format":"sereno.dashboard","format_version":1,"exported_at":"\(exportedAt)","app_version":"1",\(topExtra)
        "dashboard":{"id":"00000000-0000-0000-0000-0000000000AA","name":"Home","slug":"\(slug)",\(dashboardExtra)
        "panels":[\(panels.joined(separator: ","))]}}
        """
    }

    static func panel(
        _ number: Int,
        x: Int,
        y: Int,
        width: Int = 4,
        height: Int = 4,
        visualization: String = "table",
        sql: String = "SELECT 1",
        extra: String = ""
    ) -> String {
        let id = String(format: "00000000-0000-0000-0000-%012d", number)
        return """
        {"id":"\(id)","title":"P\(number)","x":\(x),"y":\(y),"w":\(width),"h":\(height),\
        "visualization":"\(visualization)","sql":"\(sql)"\(extra)}
        """
    }

    @Test func cleanDocumentIsValid() {
        let result = Self.validate(Self.document())
        #expect(result.isValid)
        #expect(result.issues.isEmpty)
        #expect(result.document?.dashboard.panels.count == 1)
    }

    @Test func exportedDocumentValidates() throws {
        let data = try DashboardDocument.encode(DashboardDocumentTests.sample())
        let result = DashboardValidator.validate(data: data)
        #expect(result.issues.isEmpty)
        #expect(result.document == DashboardDocumentTests.sample())
    }

    @Test func noticeSaysTheRealGuardRunsAtQueryTime() {
        let notice = Self.validate(Self.document()).notice
        #expect(notice.contains("real SQL guard"))
        #expect(notice.contains("FlowStore"))
        #expect(notice.contains("tables their text names"))
    }

    @Test func nonObjectAndGarbageAreMalformed() {
        for json in ["nope", "[1]"] {
            let result = Self.validate(json)
            #expect(!result.isValid)
            #expect(result.errors.map(\.code) == [.malformedJSON])
        }
    }

    @Test func wrongFormatIsReported() {
        let result = Self.validate(Self.document().replacingOccurrences(of: "sereno.dashboard", with: "sereno.flow"))
        #expect(result.errors.map(\.code) == [.wrongFormat])
        #expect(result.errors[0].message.contains("sereno.flow"))
        #expect(Self.validate("{}").errors.map(\.code) == [.wrongFormat])
    }

    @Test func futureOrMissingVersionIsReported() {
        let future = Self.validate(Self.document().replacingOccurrences(
            of: "\"format_version\":1",
            with: "\"format_version\":3"
        ))
        #expect(future.errors.map(\.code) == [.unsupportedVersion])
        let missing = Self.validate(#"{"format":"sereno.dashboard"}"#)
        #expect(missing.errors.map(\.code) == [.unsupportedVersion])
    }

    @Test func badSlugIsReportedReadably() {
        let result = Self.validate(Self.document(slug: "My Home"))
        #expect(result.errors.map(\.code) == [.invalidSlug])
        #expect(result.errors[0].message.contains("My Home"))
        #expect(result.errors[0].message.contains("lowercase"))
        #expect(result.document == nil)
    }

    @Test func gaugeIsReservedAndNotAvailableYet() throws {
        let result = Self.validate(Self.document(panels: [Self.panel(1, x: 0, y: 0, visualization: "gauge")]))
        let issue = try #require(result.errors.first)
        #expect(result.errors.count == 1)
        #expect(issue.code == .reservedVisualization)
        #expect(issue.message.contains("not available yet"))
        #expect(issue.panelID == UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        #expect(issue.panelTitle == "P1")
    }

    @Test func unknownVisualizationIsReported() {
        let result = Self.validate(Self.document(panels: [Self.panel(1, x: 0, y: 0, visualization: "pie")]))
        #expect(result.errors.map(\.code) == [.unknownVisualization])
        #expect(result.errors[0].message.contains("stat, table, bar, line"))
    }

    @Test func overlapCarriesPanelIDsAndTitle() throws {
        let result = Self.validate(Self.document(panels: [
            Self.panel(1, x: 0, y: 0), Self.panel(2, x: 2, y: 0),
        ]))
        let issue = try #require(result.errors.first)
        #expect(result.errors.count == 1)
        #expect(issue.code == .dashboard(.overlap))
        #expect(issue.panelID == UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        #expect(issue.panelTitle == "P2")
        #expect(result.document != nil)
    }

    @Test func boundsRefreshAndSQLIssuesCarryThrough() {
        let result = Self.validate(Self.document(panels: [
            Self.panel(1, x: 10, y: 0),
            Self.panel(2, x: 0, y: 4, sql: "DELETE FROM user_x"),
            Self.panel(3, x: 0, y: 8, extra: ",\"refresh_seconds\":1"),
        ]))
        let codes = result.errors.map(\.code)
        #expect(codes.contains(.dashboard(.frameOutOfBounds)))
        #expect(codes.contains(.dashboard(.notReadQuery)))
        #expect(codes.contains(.dashboard(.refreshTooShort)))
        #expect(result.errors.allSatisfy { $0.panelID != nil && $0.panelTitle != nil })
    }

    @Test func unknownKeysAreWarningsNotErrors() {
        let result = Self.validate(Self.document(
            panels: [Self.panel(1, x: 0, y: 0, extra: ",\"color\":\"red\"")],
            topExtra: "\"note\":1,",
            dashboardExtra: "\"folder\":\"a\","
        ))
        #expect(result.isValid)
        #expect(result.errors.isEmpty)
        #expect(result.warnings.map(\.message).sorted() == [
            "Unknown key \"dashboard.folder\" will be ignored.",
            "Unknown key \"dashboard.panels[0].color\" will be ignored.",
            "Unknown key \"note\" will be ignored.",
        ])
        #expect(result.warnings.allSatisfy { $0.code == .unknownKey })
        #expect(result.document != nil)
    }

    @Test func exportedAtMustParse() {
        let bad = Self.validate(Self.document(exportedAt: "yesterday"))
        #expect(bad.errors.map(\.code) == [.invalidExportedAt])
        let good = Self.validate(Self.document(exportedAt: "2026-09-30T12:00:00Z"))
        #expect(good.document?.exportedAt == Date(timeIntervalSince1970: 1_790_769_600))
    }

    @Test func shapeErrorsSurfaceAsMalformed() {
        let json = #"{"format":"sereno.dashboard","format_version":1,"exported_at":"2026-09-30T12:00:00Z","#
            + #""app_version":"1","dashboard":{"slug":"home"}}"#
        let result = Self.validate(json)
        #expect(result.errors.map(\.code) == [.malformedJSON])
    }
}
