// CommandsTextTests — the words of Settings › Commands (D-163 to D-165) and the pane's place in Settings.

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

struct CommandsTextTests {
    private let utc = TimeZone(identifier: "UTC") ?? .current
    private let locale = Locale(identifier: "en_US")

    @Test func paneAndDeepLinks() throws {
        #expect(SettingsPane.commands.title == "Commands")
        #expect(SettingsPane.commands.symbol == "terminal")
        #expect(SettingsPane(deepLink: "commands") == .commands)
        #expect(SettingsPane(deepLink: "Scripts") == .commands)
        let all = SettingsPane.allCases
        let index = try #require(all.firstIndex(of: .commands))
        #expect(all[index - 1] == .approvals, "after Approval channels (D-163)")
        #expect(all[index + 1] == .mcp, "before MCP")
    }

    @Test func introAndEmptyStateWords() {
        #expect(CommandsText.intro == "A Run Command step runs a script you put in Sereno's scripts folder. Sereno "
            + "can list and run those scripts, never add or change them. Each script needs your approval before its "
            + "first run and after every change.")
        #expect(CommandsText.stepCreate == "Create a script. Paste this into Terminal to make an example:")
        #expect(CommandsText.neverRuns == "Sereno never runs this for you: you paste it, so you see what it does.")
        #expect(CommandsText.folderMissingTooltip == "The folder doesn't exist yet. Step 2 below creates it.")
    }

    @Test func shortensTheHomeFolder() {
        #expect(CommandsText.shortened("/Users/someone/Library/Application Scripts/com.example.sereno")
            == "~/Library/Application Scripts/com.example.sereno")
        #expect(CommandsText.shortened("/Users/someone") == "~")
        #expect(CommandsText.shortened("/private/var/scripts") == "/private/var/scripts")
        #expect(CommandsText.shortened("/Users/") == "/Users/")
    }

    @Test func exampleBlockQuotesTheFolder() {
        let block = CommandsText.exampleSetup(folder: "/Users/someone/Library/Application Scripts/x")
        let lines = block.split(separator: "\n").map(String.init)
        #expect(lines == [
            "mkdir -p '/Users/someone/Library/Application Scripts/x' && cat > "
                + "'/Users/someone/Library/Application Scripts/x/hello' <<'SERENO'",
            "#!/bin/zsh",
            "# sereno: name = Hello",
            "# sereno: description = Prints the time as JSON",
            "# sereno: output = json",
            "exec /bin/date -u '+{\"utc\":\"%Y-%m-%dT%H:%M:%SZ\"}'",
            "SERENO",
            "chmod +x '/Users/someone/Library/Application Scripts/x/hello'",
        ])
        #expect(CommandsText.quoted("it's") == "'it'\\''s'")
        #expect(CommandsText.chmodCommand(path: "/a b/hello") == "chmod +x '/a b/hello'")
    }

    @Test func rowStatusWordsDetailsAndActions() {
        let ready = CommandsFixtures.listing("hello", status: .ready)
        #expect(CommandsText.statusWord(ready) == "Ready")
        #expect(CommandsText.primaryAction(.ready) == .testRun)
        #expect(CommandsText.primaryAction(.needsApproval) == .approve)
        #expect(CommandsText.primaryAction(.changedSinceApproval) == .reviewChanges)
        #expect(CommandsText.primaryAction(.notExecutable) == nil)
        #expect(CommandRowAction.approve.title == "Approve…")
        #expect(CommandRowAction.reviewChanges.title == "Review changes…")
        #expect(CommandRowAction.testRun.title == "Test run")

        var running = ready
        running.runState = .running(since: UITest.t0)
        #expect(CommandsText.statusWord(running) == "Running…")
        var abandoned = ready
        abandoned.runState = .abandoned(timedOutAt: UITest.t0)
        #expect(CommandsText.statusWord(abandoned) == "Still running")
        #expect(CommandsText.statusDetail(abandoned, now: UITest.t0.addingTimeInterval(190)) == "Timed out 3 min ago. "
            + "Sereno can't stop it; quit it in Activity Monitor if it's stuck.")

        let notExecutable = CommandsFixtures.listing("hello", status: .notExecutable)
        #expect(CommandsText.statusDetail(notExecutable, now: UITest.t0) == "Run chmod +x on it in Terminal.")
        let invalid = CommandsFixtures.listing("hello", status: .invalid(line: 5, message: "unknown key “timout”."))
        #expect(CommandsText.statusDetail(invalid, now: UITest.t0) == "Line 5: unknown key “timout”.")
        #expect(CommandsText.statusDetail(ready, now: UITest.t0) == nil)
    }

    @Test func detailLines() {
        let file = ScriptFile(
            name: "ookla_speedtest", kind: .regular, ownerExecutable: true, size: 412,
            modifiedAt: CommandsFixtures.dec5(15, 12)
        )
        #expect(CommandsText.fileLine(file, timeZone: utc, locale: locale)
            == "ookla_speedtest · 412 bytes · modified Dec 5, 3:12 PM")
        let summary = CommandApprovalSummary(
            sha256: "3f2a9c4d1e0b7a6f" + String(repeating: "0", count: 48), approvedAt: CommandsFixtures.dec5(15, 14)
        )
        #expect(CommandsText.approval(summary, timeZone: utc, locale: locale)
            == "Approved Dec 5, 3:14 PM · SHA-256 3f2a9c4d1e0b…")
        #expect(CommandsText.approval(nil) == "Not approved")
        #expect(CommandsText.sheetHash("3f2a9c4d" + String(repeating: "0", count: 52) + "e81b")
            == "SHA-256 3f2a9c4d…e81b")
        #expect(CommandsText.output(.json) == "JSON")
        #expect(CommandsText.output(.none) == "None")
        #expect(CommandsText.timeout(120) == "120 s")
        #expect(CommandsText.usedBy([]) == "No Flow uses it")
        #expect(CommandsText.usedBy(["ISP speed test"]) == "1 Flow: ISP speed test")
        #expect(CommandsText.usedBy(["ISP speed test", "Night check"]) == "2 Flows: ISP speed test, Night check")
    }

    @Test func flowsUsingASlug() {
        func flow(_ name: String, command: String) -> Flow {
            Flow(
                slug: Slug(rawValue: name.lowercased().replacingOccurrences(of: " ", with: "_")) ?? "f",
                name: name,
                actions: [Action(slug: "run", type: .runCommand, name: "Run", config: ["command": .string(command)])]
            )
        }
        let flows = [
            flow("Night check", command: "hello"),
            flow("Beach House", command: "other"),
            flow("ISP speed test", command: "hello"),
        ]
        #expect(CommandsText.flows(using: "hello", in: flows).map(\.name) == ["ISP speed test", "Night check"])
    }

    @Test func parameterRules() {
        #expect(CommandsText.rules(CommandParam(id: "n", type: .integer, min: 1)) == "1 or more")
        #expect(CommandsText.rules(CommandParam(id: "n", type: .number, min: 0.5, max: 2)) == "0.5–2")
        #expect(CommandsText.rules(CommandParam(id: "s", type: .string, max: 256, pattern: "^[a-z]+$"))
            == "up to 256 characters; matches ^[a-z]+$")
        #expect(CommandsText.rules(CommandParam(
            id: "e", type: .enumeration(["fast", "full"]), isRequired: false, defaultValue: "fast"
        )) == "one of fast, full; default fast")
        #expect(CommandsText.rules(CommandParam(id: "b", type: .boolean)) == "—")
        #expect(CommandsText.flag(CommandParam(id: "b", type: .boolean, flag: CommandFlag(name: "--v", joined: false)))
            == "--v")
        #expect(CommandsText.flag(CommandParam(id: "s", type: .string, flag: CommandFlag(name: "--id", joined: true)))
            == "--id=")
        #expect(CommandsText.typeName(.enumeration(["a", "b"])) == "enum")
    }

    @Test func approvalSheetWords() {
        #expect(CommandsText.approveTitle("Ookla speed test", isChange: false) == "Approve “Ookla speed test”?")
        #expect(CommandsText.approveTitle("Ookla speed test", isChange: true) == "Approve the new “Ookla speed test”?")
        let base = "Flows will be able to run this script whenever they ask. It runs as you, outside Sereno's sandbox, "
            + "and can do anything you can. Sereno checks this file before every run; if it changes, runs stop until "
            + "you approve it again. "
        #expect(CommandsText.approveMessage(execPaths: []) == base + "Programs it starts are not checked.")
        #expect(CommandsText.approveMessage(execPaths: ["/opt/homebrew/bin/speedtest"])
            == base + "Programs it starts, like /opt/homebrew/bin/speedtest, are not checked.")
        #expect(CommandsText.approveMessage(execPaths: ["/a", "/b", "/c"])
            == base + "Programs it starts, like /a and /b, are not checked.")
        #expect(CommandsText.approveReason(slug: "ookla_speedtest")
            == "approve the script “ookla_speedtest” so Flows can run it")
        #expect(CommandsText.approvedToast("Hello") == "Approved “Hello”")
        #expect(CommandsText.revokedToast("Hello") == "Approval revoked for “Hello”")
    }

    @Test func runLines() {
        let ok = CommandTestRunResult(event: ["exit_code": 0, "duration_ms": 31204, "output": nil, "stderr": ""])
        #expect(CommandsText.testRunLine(ok) == "Exit 0 · 31.2 s")
        #expect(CommandsText.testRunStderr(ok) == nil)
        let unknown = CommandTestRunResult(event: ["exit_code": nil, "duration_ms": 31204])
        #expect(CommandsText.testRunLine(unknown) == "Exit status unknown · 31.2 s")
        let failed = CommandTestRunResult(error: RunError(
            code: "command_failed", message: "“hello” exited with code 2.",
            details: ["exit_code": 2, "duration_ms": 400, "stderr": "a\nb\nc\n", "stderr_truncated": true]
        ))
        #expect(CommandsText.testRunLine(failed) == "Failed · exit 2 · 0.4 s")
        let stderr = CommandsText.testRunStderr(failed)
        #expect(stderr?.text == "a\nb\nc\n")
        #expect(stderr?.truncated == true)
        #expect(CommandsText.stderrTitle("a\nb\nc\n", truncated: false) == "Error output (3 lines)")
        #expect(CommandsText.stderrTitle("a", truncated: true) == "Error output (1 line) (last 8 KB)")
        let refused = CommandTestRunResult(error: RunError(code: "command_busy", message: "busy"))
        #expect(CommandsText.testRunLine(refused) == nil)
        let noStatus = CommandTestRunResult(error: RunError(
            code: "command_failed", message: "“hello” failed.", details: ["exit_code": nil, "duration_ms": 1500]
        ))
        #expect(CommandsText.testRunLine(noStatus) == "Failed · exit status unknown · 1.5 s")
    }
}
