// HomesDocumentTests — the document side of multiple homes (ADR 0041 §9, open question 4): the 0.4.0 floor for
// Flows that read their home, `sereno.dashboard` version 2 with `home_scope`, `:home` in panel SQL, and backup
// version 5 with home refs mapped by name. Names are invented.
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("Homes in documents")
struct HomesDocumentTests {
    static let homeA = HomeID("00000000-0000-0000-0000-00000000000A")
    static let beach = HomeID("00000000-0000-0000-0000-00000000000B")

    static func notifyFlow(_ title: String) -> Flow {
        Flow(
            slug: "door",
            name: "Door",
            actions: [
                Action(slug: "start", type: .webhook, name: "Start", config: ["path": "door"]),
                Action(slug: "tell", type: .notify, name: "Tell", config: ["title": .string(title)]),
            ],
            edges: [Edge(from: "start", to: "tell")]
        )
    }

    // MARK: - app_min_version

    @Test("a template reading the home needs 0.4.0", arguments: [
        "{{ flow.home }}: door", "{{ flow.home_id }}", "Opened in {{ trigger.device.home }}",
        "{{ flow[\"home\"] }}",
    ])
    func homePathsRaiseTheFloor(title: String) {
        #expect(FlowFormat.readsHome(Self.notifyFlow(title)))
        #expect(FlowFormat.appMinVersion(for: [Self.notifyFlow(title)]) == FlowFormat.multiHomeAppMinVersion)
    }

    @Test("other paths and plain text keep the floor", arguments: [
        "{{ flow.name }}", "{{ trigger.device.name }}", "flow.home", "{{ trigger.home }}", "{{ home }}", "{{ x",
    ])
    func otherPathsDoNot(title: String) {
        #expect(!FlowFormat.readsHome(Self.notifyFlow(title)))
        #expect(FlowFormat.appMinVersion(for: [Self.notifyFlow(title)]) == FlowFormat.exportedAppMinVersion)
    }

    @Test func homeFloorWinsOverApprovalsAndIsTheAppVersion() throws {
        var flow = Self.notifyFlow("{{ flow.home }}")
        flow.actions.append(Action(slug: "ask", type: .approval, name: "Ask", config: ["title": "ok?"]))
        #expect(FlowFormat.appMinVersion(for: [flow]) == "0.4.0")
        #expect(FlowFormat.appVersion(FlowFormat.currentAppVersion, satisfies: FlowFormat.multiHomeAppMinVersion))
        let document = try FlowExporter.document(from: Self.notifyFlow("{{ flow.home }}")) { _ in nil }
        #expect(document.requires?.appMinVersion == "0.4.0")
        #expect(throws: Never.self) { try FlowImporter.checkAppVersion(document) }
        #expect(throws: FlowFormatError.self) { try FlowImporter.checkAppVersion(document, appVersion: "0.3.0") }
    }

    // MARK: - sereno.dashboard version 2

    @Test func exportWritesTheScopeNeverTheHome() throws {
        var dashboard = DashboardDocumentTests.sample().dashboard
        dashboard.homeID = Self.beach
        let document = DashboardDocument.make(
            dashboard: dashboard, appVersion: "0.4.0", exportedAt: DashboardDocumentTests.exportedAt
        )
        #expect(document.formatVersion == 2)
        #expect(document.homeScope == .home)
        #expect(document.dashboard.homeID == nil)
        let text = try #require(String(data: DashboardDocument.encode(document), encoding: .utf8))
        #expect(text.contains("\"home_scope\" : \"home\""))
        #expect(!text.contains(Self.beach.rawValue))
        #expect(try DashboardDocument.decode(DashboardDocument.encode(document)) == document)

        dashboard.homeID = nil
        #expect(DashboardDocument.make(dashboard: dashboard, appVersion: "0.4.0").homeScope == .all)
    }

    @Test func importPicksTheHomeFromTheScope() {
        let scoped = DashboardDocument(
            exportedAt: Date(), appVersion: "0.4.0", homeScope: .home, dashboard: DashboardDocumentTests.sample()
                .dashboard
        )
        #expect(scoped.dashboard(selectedHome: Self.homeA).homeID == Self.homeA)
        #expect(scoped.dashboard(selectedHome: nil).homeID == nil)
        var all = scoped
        all.homeScope = .all
        #expect(all.dashboard(selectedHome: Self.homeA).homeID == nil)
        all.homeScope = nil
        #expect(all.resolvedHomeScope == .all)
        #expect(all.dashboard(selectedHome: Self.homeA).homeID == nil)
    }

    @Test func versionOneStillReadsWithoutAScope() {
        let result = DashboardValidatorTests.validate(DashboardValidatorTests.document())
        #expect(result.isValid)
        #expect(result.document?.homeScope == nil)
        #expect(result.document?.resolvedHomeScope == .all)
    }

    @Test func scopeIsCheckedByTheValidator() {
        let good = DashboardValidatorTests
            .validate(DashboardValidatorTests.document(topExtra: #""home_scope":"home","#))
        #expect(good.issues.isEmpty)
        #expect(good.document?.homeScope == .home)
        let bad = DashboardValidatorTests.validate(
            DashboardValidatorTests.document(topExtra: #""home_scope":"Beach House","#)
        )
        #expect(bad.errors.map(\.code) == [.invalidHomeScope])
    }

    // MARK: - :home in panel SQL

    @Test func homeIsAPanelParameter() {
        let sql = "SELECT count(*) FROM builtin_flow_runs "
            + "WHERE (:home IS NULL OR home_id = :home) AND started_at > :from"
        #expect(DashboardSQL.parameters(sql) == [":home", ":from"])
        #expect(DashboardSQL.unknownParameters(sql).isEmpty)
        #expect(DashboardSQL.unknownParameters("SELECT ':house', \"?\" -- :x\nFROM user_t").isEmpty)
        #expect(DashboardSQL.unknownParameters("SELECT * FROM user_t WHERE a = :house OR b = ? OR c = $x") == [
            ":house", "?", "$x",
        ])
    }

    @Test func unknownParameterIsAnError() {
        let home = DashboardValidatorTests.panel(
            1,
            x: 0,
            y: 0,
            sql: "SELECT * FROM builtin_flows WHERE home_id = :home"
        )
        #expect(DashboardValidatorTests.validate(DashboardValidatorTests.document(panels: [home])).issues.isEmpty)
        let bad = DashboardValidatorTests.panel(2, x: 0, y: 0, sql: "SELECT * FROM builtin_flows WHERE home = :house")
        let result = DashboardValidatorTests.validate(DashboardValidatorTests.document(panels: [bad]))
        #expect(result.errors.map(\.code) == [.unknownParameter])
        #expect(result.errors.first?.message.contains(":house") == true)
    }

    // MARK: - Backup version 5

    static func backup(flowHomes: [String?] = ["home_1"], dashboardHomes: [String?] = [nil]) -> BackupDocument {
        var backup = BackupDocumentTests.sample()
        backup.homes = [.init(ref: "home_1", name: "Beach House"), .init(ref: "home_2", name: "Home A")]
        backup.flowHomes = flowHomes
        backup.dashboardHomes = dashboardHomes
        return backup
    }

    @Test func backupHomesRoundTripWithNamesOnly() throws {
        let backup = Self.backup()
        let data = try BackupDocument.encode(backup)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"flow_homes\""))
        #expect(text.contains("\"dashboard_homes\""))
        #expect(text.contains("\"format_version\" : 5"))
        #expect(try BackupDocument.decode(data) == backup)
        #expect(BackupDocument.homeRef(at: 0) == "home_1")
    }

    @Test func olderBackupHasNoHomes() throws {
        var older = BackupDocumentTests.sample()
        older.formatVersion = 4
        let decoded = try BackupDocument.decode(BackupDocument.encode(older))
        #expect(decoded.homes.isEmpty && decoded.flowHomes.isEmpty && decoded.dashboardHomes.isEmpty)
        #expect(decoded.flowHome(at: 0, mapping: ["home_1": Self.homeA]) == nil)
    }

    @Test("inconsistent home sections are malformed", arguments: [
        (["home_1", "home_1"], [nil]), (["home_9"], [nil]), ([String?](), ["home_3"]), ([nil, nil], [nil]),
    ] as [([String?], [String?])])
    func inconsistentRefsAreMalformed(flowHomes: [String?], dashboardHomes: [String?]) throws {
        let data = try BackupDocument.encode(Self.backup(flowHomes: flowHomes, dashboardHomes: dashboardHomes))
        #expect(throws: BackupDocumentError.self) { try BackupDocument.decode(data) }
    }

    @Test func duplicateRefIsMalformed() throws {
        var backup = Self.backup()
        backup.homes.append(.init(ref: "home_1", name: "Cabin"))
        let data = try BackupDocument.encode(backup)
        #expect(throws: BackupDocumentError.self) { try BackupDocument.decode(data) }
    }

    @Test func restoreMapsByUniqueExactName() {
        let backup = Self.backup(flowHomes: ["home_1"], dashboardHomes: ["home_2"])
        let unique = backup.homeMapping(to: [(Self.beach, "Beach House"), (Self.homeA, "Home A")])
        #expect(unique == ["home_1": Self.beach, "home_2": Self.homeA])
        #expect(backup.flowHome(at: 0, mapping: unique) == Self.beach)
        #expect(backup.dashboardHome(at: 0, mapping: unique) == Self.homeA)
        // A missing name, a repeated one and a case difference all leave the entry without a home.
        let other = HomeID("00000000-0000-0000-0000-00000000000C")
        let repeated = backup.homeMapping(to: [(Self.beach, "Home A"), (other, "Home A"), (Self.homeA, "beach house")])
        #expect(repeated.isEmpty)
        #expect(backup.flowHome(at: 0, mapping: repeated) == nil)
        #expect(backup.dashboardHome(at: 0, mapping: repeated) == nil)
    }

    @Test func redactorMasksASecretShapedHomeNameAndKeepsRefs() {
        var backup = Self.backup()
        let token = "sk_live_" + String(repeating: "a1B2", count: 8)
        backup.homes[1].name = token
        let redacted = SecretRedactor(referenceNames: []).redact(backup)
        #expect(redacted.homes[0] == .init(ref: "home_1", name: "Beach House"))
        #expect(redacted.homes[1].ref == "home_2")
        #expect(redacted.homes[1].name != token)
        #expect(redacted.flowHomes == backup.flowHomes)
        #expect(redacted.dashboardHomes == backup.dashboardHomes)
    }
}
