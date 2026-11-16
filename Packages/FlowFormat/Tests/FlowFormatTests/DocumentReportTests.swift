// DocumentReportTests — the library half of `sereno-validate` (ADR 0036): lines, paths and exit statuses. The
// command itself only reads bytes and prints `DocumentReport.text`, so nothing here shells out.
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("DocumentReport (sereno-validate)")
struct DocumentReportTests {
    private static func report(_ json: String) -> DocumentReport {
        DocumentReport(validating: Data(json.utf8))
    }

    /// A one-action Flow whose action entry carries `extra`.
    private static func flow(action extra: String = "", top: String = "") -> String {
        """
        {"format":"sereno.flow","format_version":1,"flow":{"slug":"x","name":"X"},\(top)
        "actions":[{"slug":"tick","type":"schedule","name":"Tick","config":{"mode":"interval","expression":"5m"},
        "position":{"x":0,"y":0}\(extra)}],"edges":[]}
        """
    }

    @Test func sampleFlowIsCleanWithItsOneKnownWarning() throws {
        let report = try DocumentReport(validating: Fixtures.repoData("sample-flow.flow.json"))
        #expect(report.status == DocumentReport.cleanStatus)
        #expect(report.errors.isEmpty)
        #expect(report.warnings.map(\.path) == ["actions.notify_arrival.body"])
        #expect(report.text.hasSuffix("0 errors, 1 warning; valid."))
    }

    @Test(arguments: ["humidity-history.flow.json", "humidity-sampler.flow.json"])
    func bundledSamplesAreClean(name: String) throws {
        let report = try DocumentReport(validating: Fixtures.repoData("samples/" + name))
        #expect(report.lines.isEmpty)
        #expect(report.status == 0)
        #expect(report.text == "Valid.")
    }

    @Test func notJSONIsUnreadable() {
        let report = Self.report("{ nope")
        #expect(report.status == DocumentReport.unreadableStatus)
        #expect(report.lines.map(\.description) == ["error: document: The input is not a JSON object."])
        #expect(report.text.hasSuffix("Could not read the document."))
        #expect(Self.report("[1, 2]").status == 2)
    }

    @Test func unknownKeyNamesItsPath() {
        let report = Self.report(Self.flow(action: ",\"note\":\"typo\""))
        #expect(report.status == DocumentReport.errorStatus)
        #expect(report.errors.count == 1)
        #expect(report.errors.first?.path == "actions[0].note")
        #expect(report.errors.first?.description.hasPrefix("error: actions[0].note: Unknown key") == true)
        #expect(report.text.hasSuffix("1 error, 0 warnings; the Flow will not import."))
    }

    @Test func envelopeProblemsPointAtTheirField() {
        let wrong = Self.report(Self.flow().replacingOccurrences(of: "sereno.flow", with: "sereno.backup"))
        #expect(wrong.errors.map(\.path) == ["format"])
        let version = Self.report(Self.flow().replacingOccurrences(
            of: "\"format_version\":1",
            with: "\"format_version\":9"
        ))
        #expect(version.errors.map(\.path) == ["format_version"])
        let newer = Self
            .report(Self.flow(top: "\"requires\":{\"app_min_version\":\"99.0.0\",\"backends\":[\"homekit\"]},"))
        #expect(newer.errors.map(\.path) == ["requires.app_min_version"])
        #expect(newer.errors.first?.message == "This Flow needs Sereno 99.0.0 or newer.")
    }

    @Test func validationIssuesCarryActionFieldAndEdgePaths() {
        let json = """
        {"format":"sereno.flow","format_version":1,"flow":{"slug":"x","name":" ","return_action":"ghost"},
        "actions":[
          {"slug":"tick","type":"schedule","name":"Tick","config":{"mode":"interval","expression":"1s"},
           "position":{"x":0,"y":0}},
          {"slug":"say","type":"notify","name":"Say","config":{"title":"{{ tick.fired_at | nope }}"},
           "position":{"x":0,"y":140}}
        ],"edges":[{"from":"tick","to":"say"},{"from":"say","to":"tick"}]}
        """
        let report = Self.report(json)
        #expect(report.status == 1)
        let paths = Set(report.errors.map(\.path))
        #expect(paths.contains("flow"), "a blank Flow name")
        #expect(paths.contains("actions.ghost"), "return_action points at nothing; the engine files it under the slug")
        #expect(paths.contains("actions.tick.expression"), "a 1 s interval is below the 5 s floor")
        #expect(paths.contains("actions.say.title"), "unknown filter")
        #expect(paths.contains("edges.say->tick"), "an edge into a trigger")
        #expect(report.lines.allSatisfy { $0.description.hasPrefix("\($0.severity.rawValue): \($0.path): ") })
    }

    @Test func warningsAloneStayClean() {
        // Two triggers: the second is disabled, which is a warning, not an error.
        let json = """
        {"format":"sereno.flow","format_version":1,"flow":{"slug":"x","name":"X"},
        "actions":[
          {"slug":"tick","type":"schedule","name":"Tick","config":{"mode":"interval","expression":"5m"},
           "position":{"x":0,"y":0}},
          {"slug":"tock","type":"schedule","name":"Tock","config":{"mode":"interval","expression":"5m"},
           "position":{"x":340,"y":0},"enabled":false}
        ],"edges":[]}
        """
        let report = Self.report(json)
        #expect(report.status == 0)
        #expect(report.warnings.map(\.path) == ["actions.tock"])
    }

    @Test func dashboardsGoThroughTheDashboardValidator() {
        let clean = Self.report(DashboardValidatorTests.document())
        #expect(clean.status == 0)
        #expect(clean.lines.isEmpty)
        let broken = Self.report(DashboardValidatorTests.document(
            panels: [DashboardValidatorTests.panel(1, x: 0, y: 0, visualization: "pie")]
        ))
        #expect(broken.status == 1)
        #expect(broken.errors.first?.path == "dashboard.panels[\"P1\"]")
        #expect(broken.errors.first?.message.contains("unknown visualization") == true)
        #expect(broken.text.hasSuffix("1 error, 0 warnings; the dashboard will not import."))
    }

    /// D-127: `sereno-validate` refuses a dashboard whose SQL names an engine table, with the panel's path.
    @Test func aDashboardReadingRunsFails() {
        let report = Self.report(DashboardValidatorTests.document(
            panels: [DashboardValidatorTests.panel(1, x: 0, y: 0, sql: "SELECT count(*) FROM runs")]
        ))
        #expect(report.status == DocumentReport.errorStatus)
        #expect(report.errors.map(\.path) == ["dashboard.panels[\"P1\"]"])
        #expect(report.errors.first?.message.contains("\"runs\"") == true)
    }

    /// ADR 0037 §6: the input's `format` picks the aliases validator.
    @Test func capabilityAliasesGoThroughTheAliasesValidator() throws {
        let clean = try DocumentReport(validating: Fixtures.repoData("samples/eve-energy.capability_aliases.json"))
        #expect(clean.status == DocumentReport.cleanStatus)
        #expect(clean.isAliases)
        #expect(clean.text == "Valid.")
        let broken = Self.report("""
        {"format":"sereno.capability_aliases","format_version":1,"aliases":[
        {"characteristic":"nope","name":"X","kind":{"text":{}}}]}
        """)
        #expect(broken.status == DocumentReport.errorStatus)
        #expect(broken.errors.map(\.path) == ["aliases[0].characteristic"])
        #expect(broken.text.hasSuffix("1 error, 0 warnings; the aliases will not import."))
    }
}
