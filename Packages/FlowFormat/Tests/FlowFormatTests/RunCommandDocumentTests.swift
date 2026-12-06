// RunCommandDocumentTests — Run Command in the document layer (ADR 0042 §10): schema, document rules,
// `credential_misuse`, the app version floor, catalog findings, the import sheet's command data, backups.
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("Run Command in documents (ADR 0042 §10)")
struct RunCommandDocumentTests {
    /// The repository root, five levels above this file.
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static let fixtureSHA = String(repeating: "ab", count: 32)

    /// A catalog holding `Fixtures/scripts/ookla_speedtest`, approved or not.
    static func catalog(approved: Bool, executable: Bool = true) throws -> CommandCatalogSnapshot {
        let contents = try Data(contentsOf: repoRoot.appendingPathComponent("Fixtures/scripts/ookla_speedtest"))
        let file = ScriptFile(
            name: "ookla_speedtest", kind: .regular, ownerExecutable: executable, size: Int64(contents.count),
            sha256: fixtureSHA, contents: contents
        )
        let approval = CommandApprovalRecord(
            slug: "ookla_speedtest", sha256: fixtureSHA, approvedAt: Date(timeIntervalSince1970: 0),
            content: contents, mac: "x"
        )
        return CommandCatalogSnapshot.make(
            folder: nil, folderExists: true, files: [file], approvals: approved ? [approval] : [],
            approvalIsValid: { _ in true }
        )
    }

    static func flow(command: JSONValue = "ookla_speedtest", params: JSONValue = [:]) -> Flow {
        let trigger = Action(slug: "start", type: .schedule, name: "Start", config: [
            "mode": "cron",
            "expression": "*/30 * * * *",
        ])
        let run = Action(
            slug: "speedtest", type: .runCommand, name: "Speed test",
            config: ["command": command, "params": params]
        )
        return Flow(
            slug: "speed",
            name: "Speed",
            actions: [trigger, run],
            edges: [Edge(from: "start", to: "speedtest")]
        )
    }

    static func document(_ flow: Flow) throws -> FlowDocument {
        try FlowExporter.document(from: flow) { _ in nil }
    }

    // MARK: - Schema and document rules

    @Test func schemaListsTheTypeAndItsConfig() throws {
        let data = try FlowFormat.schemaData()
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(text.contains("\"run_command\""))
        let schema = try JSONDecoder().decode(JSONValue.self, from: data)
        let config = schema["$defs"]?["runCommandConfig"]
        #expect(config?["required"] == ["command"])
        #expect(config?["properties"]?["command"]?["pattern"] == "^[a-z][a-z0-9_]{0,47}$")
        let types = schema["$defs"]?["action"]?["properties"]?["type"]?["enum"]?.arrayValue ?? []
        #expect(types.count == ActionType.allCases.count)
        #expect(Set(types.compactMap(\.stringValue)) == Set(ActionType.allCases.map(\.rawValue)))
    }

    @Test func aGoodStepIsClean() throws {
        let params: JSONValue = ["server_id": 1234, "label": "{{ trigger.mode }}", "on": true, "unset": nil]
        #expect(try FlowValidator.validate(Self.document(Self.flow(params: params))).isEmpty)
    }

    @Test("the document rules are errors", arguments: [
        (JSONValue.string("Ookla"), [:] as JSONValue, "command"),
        (JSONValue.string("ookla.sh"), [:] as JSONValue, "command"),
        (JSONValue.string("ookla_speedtest"), ["Server": 1] as JSONValue, "params[\"Server\"]"),
        (JSONValue.string("ookla_speedtest"), ["server": [1]] as JSONValue, "params[\"server\"]"),
        (JSONValue.string("ookla_speedtest"), ["server": ["a": 1]] as JSONValue, "params[\"server\"]"),
    ])
    func documentRules(command: JSONValue, params: JSONValue, field: String) throws {
        let issues = try FlowValidator.validate(Self.document(Self.flow(command: command, params: params)))
        #expect(issues.contains { $0.severity == .error && $0.field == field }, "\(issues)")
    }

    @Test("a credential in a parameter is credential_misuse", arguments: [
        "{{ credentials.isp_token }}",
        "Bearer {{ credentials.isp_token }}",
        "$credential:isp_token",
    ])
    func credentialInParams(value: String) throws {
        let document = try Self.document(Self.flow(params: ["token": .string(value)]))
        let issues = FlowValidator.validate(document)
        let issue = try #require(issues.first { $0.field == "params[\"token\"]" })
        #expect(issue.severity == .error)
        #expect(issue.message.hasPrefix("credential_misuse: "))
        #expect(issue.message.contains("a credential can't be passed to a script."))
        #expect(!issue.message.contains("isp_token"))
        #expect(throws: FlowFormatError.self) { try FlowImporter.flow(from: document) }
    }

    @Test func otherInvalidConfigIsNotRelabelled() throws {
        let issues = try FlowValidator.validate(Self.document(Self.flow(params: ["x": [1]])))
        #expect(issues.allSatisfy { !$0.message.hasPrefix("credential_misuse") })
    }

    // MARK: - App version

    @Test func runCommandSetsTheNewestFloor() throws {
        var flow = Self.flow()
        flow.actions.append(Action(slug: "ask", type: .approval, name: "Ask", config: ["title": "{{ flow.home }}"]))
        #expect(FlowFormat.appMinVersion(for: [flow]) == FlowFormat.runCommandAppMinVersion)
        #expect(FlowFormat.runCommandAppMinVersion == "0.5.0")
        #expect(FlowFormat.appVersion(FlowFormat.currentAppVersion, satisfies: FlowFormat.runCommandAppMinVersion))
        let document = try Self.document(Self.flow())
        #expect(document.requires?.appMinVersion == "0.5.0")
        #expect(throws: Never.self) { try FlowImporter.checkAppVersion(document) }
        #expect(throws: FlowFormatError.requiresNewerApp(required: "0.5.0")) {
            try FlowImporter.checkAppVersion(document, appVersion: "0.4.0")
        }
    }

    // MARK: - Catalog findings (the app's validator)

    @Test func noCatalogMeansNoCatalogFindings() throws {
        let document = try Self.document(Self.flow(command: "not_here", params: ["x": 1]))
        #expect(FlowValidator.validate(document, commands: nil) == FlowValidator.validate(document))
        #expect(FlowValidator.validate(document, commands: .unavailable) == FlowValidator.validate(document))
        #expect(FlowCommands.uses(in: document, catalog: nil).map(\.status) == [nil])
        #expect(FlowCommands.uses(in: document, catalog: .unavailable).map(\.status) == [nil])
    }

    @Test func aReadyCommandWithMatchingParamsIsClean() throws {
        let document = try Self.document(Self.flow(params: ["server_id": 1234]))
        let catalog = try Self.catalog(approved: true)
        #expect(FlowValidator.validate(document, commands: catalog).isEmpty)
        let use = try #require(FlowCommands.uses(in: document, catalog: catalog).first)
        #expect(use.command == "ookla_speedtest")
        #expect(use.status == .ready)
        #expect(use.displayName == "Ookla speed test")
        #expect(use.steps.map(\.action) == ["speedtest"])
        let allMatch = use.steps.allSatisfy(\.paramsMatch)
        #expect(allMatch)
    }

    @Test func statusFindingsAreWarnings() throws {
        let document = try Self.document(Self.flow())
        struct Case {
            var catalog: CommandCatalogSnapshot
            var code: String
            var sentence: String
        }
        let cases = try [
            Case(
                catalog: CommandCatalogSnapshot(available: true), code: FlowCommands.unknownCode,
                sentence: "Not in the scripts folder."
            ),
            Case(
                catalog: Self.catalog(approved: false), code: FlowCommands.notReadyCode,
                sentence: "Needs your approval in Settings › Commands."
            ),
            Case(
                catalog: Self.catalog(approved: true, executable: false), code: FlowCommands.notReadyCode,
                sentence: "Can't run: Not executable."
            ),
        ]
        for testCase in cases {
            let (code, sentence) = (testCase.code, testCase.sentence)
            let issues = FlowValidator.validate(document, commands: testCase.catalog)
            #expect(issues.count == 1, "\(issues)")
            let issue = try #require(issues.first)
            #expect(issue.severity == .warning)
            #expect(issue.action == "speedtest")
            #expect(issue.field == "command")
            #expect(issue.message.hasPrefix(code + ": Action \"speedtest\" runs \"ookla_speedtest\". "))
            #expect(issue.message.contains(sentence))
            #expect(throws: Never.self) { try FlowImporter.flow(from: document) }
        }
    }

    @Test func paramMismatchesAreWarningsAndNeverEchoValues() throws {
        let catalog = try Self.catalog(approved: true)
        let document = try Self.document(Self.flow(params: ["server_id": "-5", "foo": "bar"]))
        let issues = FlowValidator.validate(document, commands: catalog)
        #expect(issues.allSatisfy { $0.severity == .warning })
        #expect(issues.map(\.field) == ["params[\"foo\"]", "params[\"server_id\"]"])
        #expect(issues[0].message == "command_param_unknown: Action \"speedtest\" sets “foo”, which the script "
            + "doesn't declare. It is ignored.")
        #expect(issues[1].message == "command_param_invalid: Action \"speedtest\" server_id: Can't start with “-”.")
        #expect(issues.allSatisfy { !$0.message.contains("bar") && !$0.message.contains("-5") })
        #expect(issues.allSatisfy(FlowCommands.isCatalogFinding))
        let misuse = try Self.document(Self.flow(params: ["token": "{{ credentials.isp_token }}"]))
        let credential = try #require(FlowValidator.validate(misuse, commands: catalog).first {
            $0.message.hasPrefix(FlowCommands.credentialMisuseCode)
        })
        #expect(!FlowCommands.isCatalogFinding(credential))

        let step = try #require(FlowCommands.uses(in: document, catalog: catalog).first?.steps.first)
        #expect(step.undeclaredParams == ["foo"])
        #expect(step.invalidValues == [.init(parameter: "server_id", message: "Can't start with “-”.")])
        #expect(!step.paramsMatch)
    }

    @Test func templatesAndEmptyValuesAreNotCheckedAsLiterals() throws {
        let catalog = try Self.catalog(approved: true)
        for value: JSONValue in ["{{ trigger.mode }}", "", nil] {
            let document = try Self.document(Self.flow(params: ["server_id": value]))
            #expect(FlowValidator.validate(document, commands: catalog).isEmpty)
        }
    }

    @Test func aMissingRequiredParamIsReported() throws {
        let header = """
        #!/bin/zsh
        # sereno: name = Needs one
        # sereno: param host = string
        # sereno: param port = integer, default 80
        exec /usr/bin/true "$@"

        """
        let file = ScriptFile(
            name: "needs_one", kind: .regular, ownerExecutable: true, size: 10, sha256: Self.fixtureSHA,
            contents: Data(header.utf8)
        )
        let catalog = CommandCatalogSnapshot.make(
            folder: nil, folderExists: true, files: [file], approvals: [], approvalIsValid: { _ in true }
        )
        let document = try Self.document(Self.flow(command: "needs_one"))
        let issues = FlowValidator.validate(document, commands: catalog)
        #expect(issues.map { $0.message.prefix { $0 != ":" } } == ["command_not_ready", "command_param_missing"])
        #expect(issues.last?.message.hasSuffix("doesn't set “host”, which the script requires.") == true)
        #expect(FlowCommands.uses(in: document, catalog: catalog).first?.steps.first?.missingParams == ["host"])
    }

    @Test func usesAreDistinctInFirstUseOrder() throws {
        var flow = Self.flow()
        flow.actions.append(Action(
            slug: "again",
            type: .runCommand,
            name: "Again",
            config: ["command": "ookla_speedtest"]
        ))
        flow.actions.append(Action(slug: "other", type: .runCommand, name: "Other", config: ["command": "hello"]))
        flow.actions.append(Action(slug: "bad", type: .runCommand, name: "Bad", config: ["command": "Bad Name"]))
        let uses = try FlowCommands.uses(in: flow.actions, catalog: Self.catalog(approved: true))
        #expect(uses.map(\.command) == ["ookla_speedtest", "hello"])
        #expect(uses.map(\.status) == [.ready, .missing])
        #expect(uses.first?.steps.map(\.action) == ["speedtest", "again"])
    }

    @Test func statusSentences() {
        #expect(FlowCommands.statusSentence(nil) == nil)
        #expect(FlowCommands.statusSentence(.ready) == nil)
        #expect(FlowCommands.statusSentence(.changedSinceApproval) == "Changed since approval.")
        #expect(FlowCommands.statusSentence(.invalid(line: 3, message: "unknown key"))?
            .hasPrefix("Can't run: ") == true)
    }

    // MARK: - Export, redaction, backups

    @Test func redactionLeavesARunCommandConfigAlone() {
        let params: JSONValue = ["server_id": 1234, "label": "{{ trigger.mode }}", "on": true]
        let config: JSONValue = ["command": "ookla_speedtest", "params": params, "timeout_seconds": 120]
        #expect(SecretRedactor().redact(config) == config)
    }

    @Test func backupsCarryNoCommandApprovals() throws {
        let backup = try BackupDocument(
            exportedAt: Date(timeIntervalSince1970: 0), appVersion: FlowFormat.currentAppVersion,
            flows: [Self.document(Self.flow())]
        )
        let text = try #require(String(data: BackupDocument.encode(backup), encoding: .utf8))
        #expect(text.contains("\"run_command\""))
        #expect(!text.contains("command_approvals") && !text.contains("sha256") && !text.contains("approved_at"))
        let roundTrip = try BackupDocument.decode(BackupDocument.encode(backup))
        #expect(roundTrip.flows == backup.flows)
    }
}
