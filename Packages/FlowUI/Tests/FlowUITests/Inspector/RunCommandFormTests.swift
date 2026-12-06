// RunCommandFormTests — the Run Command inspector's words and checks (D-166), the node line (D-168, D-169), run
// history (D-167) and the import sheet's Commands rows (D-168), over a catalog built in memory.

import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import Testing

enum CommandFixtures {
    static let speedtest = CommandSpec(
        name: "Ookla speed test",
        description: "Measures the line.",
        output: .json,
        timeoutSeconds: 120,
        params: [
            CommandParam(
                id: "server_id", type: .integer, isRequired: true, min: 1,
                flag: CommandFlag(name: "--server-id", joined: true)
            ),
            CommandParam(id: "mode", type: .enumeration(["fast", "full"]), isRequired: false, defaultValue: "fast"),
            CommandParam(id: "label", type: .string, isRequired: false, pattern: "[0-9a-z.-]+"),
            CommandParam(
                id: "verbose",
                type: .boolean,
                isRequired: false,
                flag: CommandFlag(name: "-v", joined: false)
            ),
        ],
        interpreter: "/bin/sh"
    )

    static func listing(_ slug: String, status: CommandStatus, spec: CommandSpec? = speedtest) -> CommandListing {
        CommandListing(
            slug: slug,
            file: ScriptFile(name: slug, kind: .regular, ownerExecutable: true, size: 100),
            spec: spec,
            status: status,
            approval: nil
        )
    }

    static func catalog(_ listings: CommandListing...) -> CommandCatalogSnapshot {
        CommandCatalogSnapshot(available: true, folderExists: true, commands: listings)
    }
}

@Suite("Inspector — Run Command form (D-166)")
struct RunCommandFormTests {
    @Test("the popup lists Ready commands only, by header name")
    func choices() {
        let catalog = CommandFixtures.catalog(
            CommandFixtures.listing("ookla_speedtest", status: .ready),
            CommandFixtures.listing("backup_nas", status: .needsApproval),
            CommandFixtures.listing("alpha", status: .ready, spec: CommandSpec(name: "Alpha", interpreter: "/bin/sh"))
        )
        #expect(RunCommandForm.choices(catalog).map(\.slug) == ["alpha", "ookla_speedtest"])
        #expect(RunCommandForm.choices(nil).isEmpty)
    }

    @Test("a slug that is not Ready gets the D-166 status line")
    func statusLines() {
        let catalog = CommandFixtures.catalog(
            CommandFixtures.listing("ookla_speedtest", status: .needsApproval),
            CommandFixtures.listing("changed_one", status: .changedSinceApproval),
            CommandFixtures.listing("not_exec", status: .notExecutable),
            CommandFixtures.listing("ready_one", status: .ready)
        )
        #expect(RunCommandForm.statusLine(slug: "missing_one", catalog: catalog)?.text
            == "No script “missing_one” in Sereno's scripts folder.")
        #expect(RunCommandForm.statusLine(slug: "ookla_speedtest", catalog: catalog)
            == .init(
                text: "“Ookla speed test” needs your approval before it can run.",
                link: "Approve it in Settings › Commands ›"
            ))
        #expect(RunCommandForm.statusLine(slug: "changed_one", catalog: catalog)?.text
            == "“Ookla speed test” changed since you approved it. Runs are refused until you approve it again.")
        #expect(RunCommandForm.statusLine(slug: "not_exec", catalog: catalog)?.text
            == "“not_exec” can't run: Run chmod +x on it in Terminal.")
        #expect(RunCommandForm.statusLine(slug: "ready_one", catalog: catalog) == nil)
        #expect(RunCommandForm.statusLine(slug: "anything", catalog: nil) == nil)
        #expect(RunCommandForm.statusLine(slug: "anything", catalog: .unavailable) == nil)
    }

    @Test("parameter labels and help come from the header")
    func help() {
        let params = CommandFixtures.speedtest.params
        #expect(RunCommandForm.label("server_id") == "Server id")
        #expect(RunCommandForm.help(params[0]) == "Whole number, 1 or more. Passed as --server-id=<value>.")
        #expect(RunCommandForm.help(params[1]) == "One of fast, full. Optional.")
        #expect(RunCommandForm.help(params[2]) == "Text matching ^[0-9a-z.-]+$, up to 256 characters. Optional.")
        #expect(RunCommandForm.help(params[3]) == "On or off. Optional. Passed as -v when on.")
        var helped = params[0]
        helped.help = "From speedtest --servers."
        #expect(RunCommandForm.help(helped).hasSuffix("\nFrom speedtest --servers."))
    }

    @Test("problems: required, a failing literal, a template, a credential and an undeclared key")
    func problems() {
        let spec = CommandFixtures.speedtest
        #expect(RunCommandForm.problems(spec: spec, config: ["command": "ookla_speedtest"]).map(\.text)
            == ["Required by the script."])
        let config: [String: JSONValue] = [
            "command": "ookla_speedtest",
            "params": ["server_id": 0, "mode": "slow", "label": "{{ trigger.value }}", "foo": "x"],
        ]
        let found = RunCommandForm.problems(spec: spec, config: config)
        #expect(found.map(\.text) == [
            "Must be 1 or more.", "Must be one of fast, full.", "The script has no parameter “foo”. It is ignored.",
        ])
        #expect(found.last?.isUndeclared == true)
        #expect(found.last?.severity == .warning)
        let credential = RunCommandForm.problems(
            spec: spec, config: ["params": ["server_id": "{{ credentials.api_key }}"]]
        )
        #expect(credential.map(\.text) == ["A credential can't be passed to a script."])
        #expect(RunCommandForm.problems(spec: spec, config: ["params": ["label": "-x", "server_id": 3]]).map(\.text)
            == ["Can't start with “-”."])
    }

    @Test("output line and the footer's timeout help")
    func outputAndTimeout() {
        #expect(RunCommandForm.outputLine(.json) == "JSON, parsed for the next steps")
        #expect(RunCommandForm.outputLine(.none) == "Nothing (output is ignored)")
        #expect(RunCommandForm.timeoutHelp(CommandFixtures.speedtest)
            == "The script allows up to 120 s; the lower limit applies.")
        #expect(RunCommandForm.running(seconds: 12) == "Running… 12 s")
    }

    @Test("the schema names the two keys and the symbol is terminal (D-169)")
    func schemaAndSymbol() {
        #expect(ActionSchemas.fields(for: .runCommand).map(\.key) == ["command", "params"])
        #expect(ActionSymbols.name(for: .runCommand) == "terminal")
        #expect(ActionType.runCommand.summaryDescription == "Runs an approved script from Sereno's scripts folder.")
    }

    @Test("⌘K finds Run Command by script, shell, command and terminal (D-169)")
    func paletteWords() {
        for word in ["script", "shell", "terminal"] {
            #expect(PaletteSearch.actions(word).contains { $0.type == .runCommand }, "\(word)")
        }
    }
}

@Suite("Canvas — Run Command node (D-168, D-169)")
struct RunCommandNodeTests {
    private func subtitle(_ config: [String: JSONValue], _ catalog: CommandCatalogSnapshot?) -> CanvasSubtitle {
        let action = Action(slug: "speed", type: .runCommand, name: "Speed", config: config)
        return CanvasSubtitles.subtitle(for: action, devices: CanvasDeviceNames.notLoaded.with(commands: catalog))
    }

    @Test("no command reads No script; a Ready one its header name, plain")
    func plainLines() {
        #expect(subtitle([:], nil).text == "No script")
        let ready = CommandFixtures.catalog(CommandFixtures.listing("ookla_speedtest", status: .ready))
        let line = subtitle(["command": "ookla_speedtest", "params": ["server_id": 3]], ready)
        #expect(line.text == "Ookla speed test")
        #expect(line.warning == nil)
        #expect(subtitle(["command": "ookla_speedtest"], nil).text == "ookla_speedtest")
    }

    @Test("a command that is not Ready shows the slug in warning and hovers the D-166 line")
    func notReady() {
        let catalog = CommandFixtures.catalog(CommandFixtures.listing("ookla_speedtest", status: .needsApproval))
        let line = subtitle(["command": "ookla_speedtest"], catalog)
        #expect(line.text == "ookla_speedtest")
        #expect(line.warningLength == "ookla_speedtest".utf16.count)
        #expect(line.toolTip == "“Ookla speed test” needs your approval before it can run.")
        let missing = subtitle(["command": "gone"], catalog)
        #expect(missing.toolTip == "No script “gone” in Sereno's scripts folder.")
    }

    @Test("a Ready command whose params mismatch carries the warning too")
    func mismatch() {
        let catalog = CommandFixtures.catalog(CommandFixtures.listing("ookla_speedtest", status: .ready))
        let line = subtitle(["command": "ookla_speedtest"], catalog)
        #expect(line.text == "Ookla speed test")
        #expect(line.toolTip == "Doesn't set “server_id”, which the script requires.")
    }
}

@Suite("Runs — Run Command step (D-167)")
struct RunCommandRunTextTests {
    @Test("the summary line on success and on failure")
    func summary() {
        let output: JSONValue = [
            "command": "ookla_speedtest", "exit_code": 0, "duration_ms": 31200, "params": ["server_id": 1234],
        ]
        #expect(RunCommandRunText.summary(slug: "x", output: output, error: nil) == "ookla_speedtest · exit 0 · 31.2 s")
        let failed = RunCommandFailure.failed(
            "ookla_speedtest",
            exitCode: 2,
            durationMs: 400,
            stderr: "",
            truncated: false
        )
        .actionError
        let error = RunError(code: failed.code, message: failed.message, details: failed.details)
        #expect(RunCommandRunText.summary(slug: "ookla_speedtest", output: nil, error: error)
            == "ookla_speedtest · failed · exit 2 · 0.4 s")
        let unknown = RunCommandFailure.failed("a", exitCode: nil, durationMs: 400, stderr: "", truncated: false)
            .actionError
        #expect(RunCommandRunText.summary(
            slug: "a", output: nil, error: RunError(
                code: unknown.code,
                message: unknown.message,
                details: unknown.details
            )
        ) == "a · failed · exit status unknown · 0.4 s")
        let refused = RunCommandFailure.notApproved("a").actionError
        #expect(RunCommandRunText.summary(
            slug: "a", output: nil, error: RunError(code: refused.code, message: refused.message)
        ) == nil)
    }

    @Test("the Ran line maps params through the header, quoting an entry with a space")
    func ranLine() {
        let line = RunCommandRunText.ranLine(
            slug: "ookla_speedtest", params: ["server_id": 1234, "verbose": true],
            spec: CommandFixtures.speedtest
        )
        #expect(line == "Ran: ookla_speedtest --server-id=1234 fast -v")
        #expect(RunCommandRunText.quoted("Living Room") == "'Living Room'")
        #expect(RunCommandRunText.ranLine(slug: "a", params: ["server_id": 1], spec: nil) == nil)
    }

    @Test("Error output with the truncation note")
    func errorOutput() {
        let output: JSONValue = ["stderr": "warn", "stderr_truncated": true]
        #expect(RunCommandRunText.errorOutput(output: output, error: nil)
            == .init(title: "Error output (last 8 KB)", text: "warn"))
        #expect(RunCommandRunText.errorOutput(output: ["stderr": ""], error: nil) == nil)
    }

    @Test("the test result leads with the summary line")
    func result() {
        let output: JSONValue = ["command": "ookla_speedtest", "exit_code": 0, "duration_ms": 1500, "stderr": "w"]
        let presentation = TestResultPresentation(
            output: output, error: nil, durationMilliseconds: 1500, type: .runCommand, command: "ookla_speedtest"
        )
        #expect(presentation.succeeded)
        #expect(presentation.headline == "ookla_speedtest · exit 0 · 1.5 s")
        #expect(presentation.errorOutput?.text == "w")
    }
}

@Suite("Import — Commands section (D-168)")
struct ImportCommandsTests {
    @Test("one row per distinct slug with its status and mismatches")
    func rows() {
        let catalog = CommandFixtures.catalog(CommandFixtures.listing("ookla_speedtest", status: .ready))
        let actions = [
            Action(
                slug: "a",
                type: .runCommand,
                name: "A",
                config: ["command": "ookla_speedtest", "params": ["foo": 1]]
            ),
            Action(slug: "b", type: .runCommand, name: "B", config: ["command": "backup_nas"]),
        ]
        let rows = FlowCommands.uses(in: actions, catalog: catalog).map(ImportCommandRow.init)
        #expect(rows.map(\.slug) == ["ookla_speedtest", "backup_nas"])
        #expect(rows[0].isReady)
        #expect(rows[0].statusText == "Ready")
        #expect(rows[0].mismatches == [
            "Sets “foo”, which the script doesn't declare. It is ignored.",
            "Doesn't set “server_id”, which the script requires.",
        ])
        #expect(!rows[1].isReady)
        #expect(rows[1].statusText
            == "Not in the scripts folder. The step fails until you add the script and approve it.")
    }

    @Test("the plan checks against the live catalog: warnings that never block, listed once (Commands section)")
    func planUsesLiveCatalog() {
        let document = FlowDocument(
            flow: .init(slug: "speed", name: "Speed"),
            actions: [
                .init(slug: "start", type: .webhook, name: "Start", config: ["path": "speed"]),
                .init(slug: "run", type: .runCommand, name: "Run", config: ["command": "backup_nas"]),
            ],
            edges: [.init(from: "start", to: "run")]
        )
        let catalog = CommandFixtures.catalog(CommandFixtures.listing("ookla_speedtest", status: .ready))
        let plan = FlowImportPlan(
            document: document, devices: [], credentialNames: [], existing: nil, commands: catalog
        )
        #expect(plan.issues.contains { $0.message.hasPrefix(FlowCommands.unknownCode + ": ") })
        #expect(plan.commandWarnings.count == 1)
        #expect(!plan.warnings.contains(where: FlowCommands.isCatalogFinding))
        #expect(!plan.blocked)
        #expect(plan.commandUses.map(\.command) == ["backup_nas"])
        #expect(plan.commandUses.first?.status == .missing)

        let offline = FlowImportPlan(document: document, devices: [], credentialNames: [], existing: nil)
        #expect(offline.commandWarnings.isEmpty)
        #expect(offline.commandUses.first?.status == nil)
    }

    @Test("What it does names each Run Command step")
    func summary() {
        let document = FlowDocument(
            flow: .init(slug: "speed", name: "Speed"),
            actions: [
                .init(slug: "run", type: .runCommand, name: "Run", config: ["command": "ookla_speedtest"]),
            ],
            edges: []
        )
        let summary = ImportSummary(document: document, rows: [])
        #expect(summary.scripts == ["ookla_speedtest"])
        #expect(!summary.isEmpty)
    }
}

@Suite("AppModel — command catalog")
@MainActor
struct AppModelCommandsTests {
    actor FakeCommands: CommandsService {
        var snapshot: CommandCatalogSnapshot
        private(set) var reads = 0

        init(_ snapshot: CommandCatalogSnapshot) {
            self.snapshot = snapshot
        }

        func set(_ next: CommandCatalogSnapshot) {
            snapshot = next
        }

        func commandCatalog() async -> CommandCatalogSnapshot {
            reads += 1
            return snapshot
        }

        func approveCommand(slug _: String, sha256 _: String) async throws -> CommandApprovalOutcome {
            .notFound
        }

        func revokeCommandApproval(slug _: String) async throws {}
        func approvedCommandContent(slug _: String) async -> Data? {
            nil
        }

        func testRunCommand(slug _: String, params _: [String: JSONValue]) async -> CommandTestRunResult {
            CommandTestRunResult()
        }

        func revealCommand(slug _: String) async {}
        func openScriptsFolder() async {}
    }

    @Test("reloadCommandCatalog reads through the service and keeps the snapshot")
    func reload() async throws {
        let model = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        let first = CommandFixtures.catalog(CommandFixtures.listing("ookla_speedtest", status: .needsApproval))
        let fake = FakeCommands(first)
        model.commandsService = fake
        #expect(model.commandCatalog == nil)
        await model.reloadCommandCatalog()
        #expect(model.commandCatalog == first)
        let second = CommandFixtures.catalog(CommandFixtures.listing("ookla_speedtest", status: .ready))
        await fake.set(second)
        await model.reloadCommandCatalog()
        #expect(model.commandCatalog?.status(of: "ookla_speedtest") == .ready)
        #expect(await fake.reads == 2)
    }

    @Test("Open Settings › Commands deep-links the pane")
    func settingsLink() throws {
        let model = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        model.showCommandsSettings()
        #expect(model.selectedSection == .settings)
        #expect(model.settingsPane == "commands")
    }
}
