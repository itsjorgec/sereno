// CommandCatalogTests — file names, status order, the snapshot, approvals and lint (ADR 0042 §4, §7, §8; D-164).

import FlowEngine
import Foundation
import Testing

@Suite("CommandCatalog")
struct CommandCatalogTests {
    private static let sha = String(repeating: "a", count: 64)

    private static func file(
        _ name: String,
        _ text: String = CommandFixture.hello,
        kind: ScriptFile.Kind = .regular,
        executable: Bool = true,
        sha256: String? = sha
    ) -> ScriptFile {
        let data = Data(text.utf8)
        return ScriptFile(
            name: name, kind: kind, ownerExecutable: executable, size: Int64(data.count),
            sha256: kind == .regular ? sha256 : nil, contents: kind == .regular ? data : nil
        )
    }

    private static func approval(_ slug: String, sha256: String = sha) -> CommandApprovalRecord {
        CommandApprovalRecord(
            slug: slug,
            sha256: sha256,
            approvedAt: Date(timeIntervalSince1970: 0),
            content: Data(),
            mac: "m"
        )
    }

    @Test("The slug rule and the D-164 reasons for other files", arguments: [
        ("hello", CommandFileName.Classification.command),
        ("ookla_speedtest", .command),
        (".DS_Store", .hidden),
        ("speedtest.sh", .other(.hasExtension(suggestedName: "speedtest"))),
        ("My.Script", .other(.hasExtension(suggestedName: nil))),
        ("My-Script", .other(.invalidCharacters)),
        ("9lives", .other(.invalidCharacters)),
        (String(repeating: "a", count: 49), .other(.tooLong)),
    ])
    func names(name: String, expected: CommandFileName.Classification) {
        #expect(CommandFileName.classify(name: name, kind: .regular) == expected)
    }

    @Test("The kind wins over the name; reason messages")
    func kindsAndMessages() {
        #expect(CommandFileName.classify(name: "hello", kind: .symbolicLink) == .other(.link))
        #expect(CommandFileName.classify(name: "old", kind: .directory) == .other(.directory))
        #expect(CommandFileName.classify(name: "fifo", kind: .other) == .other(.notRegularFile))
        #expect(CommandFileName.classify(name: "", kind: .regular) == .hidden)
        #expect(CommandFileName.isValidSlug(String(repeating: "a", count: 48)))
        #expect(!CommandFileName.isValidSlug("a b"))
        #expect(!CommandFileName.isValidSlug(""))
        let messages: [OtherScriptFileReason: String] = [
            .hasExtension(suggestedName: "speedtest"): "Names can't have an extension. Rename it to speedtest.",
            .hasExtension(suggestedName: nil): "Names can't have an extension.",
            .invalidCharacters: "Use lowercase letters, digits and _ only, starting with a letter.",
            .tooLong: "Names can be at most 48 characters.",
            .link: "A link. Put a small script here instead.",
            .directory: "A folder.",
            .notRegularFile: "Not a regular file.",
        ]
        for (reason, message) in messages {
            #expect(reason.message == message)
        }
    }

    @Test("Status order: header, then execute bit, then approval, then hash")
    func statusOrder() {
        let good = CommandHeader.parse(Data(CommandFixture.hello.utf8))
        let bad = CommandHeader.parse(Data("#!/bin/zsh\n# sereno: nope = 1\n".utf8))
        let file = Self.file("hello")
        #expect(CommandStatus.evaluate(
            file: file,
            header: good,
            approval: Self.approval("hello"),
            approvalIsValid: true
        )
            == .ready)
        let notExec = Self.file("hello", executable: false)
        #expect(
            CommandStatus.evaluate(file: notExec, header: bad, approval: nil, approvalIsValid: false)
                == .invalid(line: 2, message: "unknown key “nope”."),
            "a bad header says so before the execute bit"
        )
        #expect(CommandStatus.evaluate(file: notExec, header: good, approval: nil, approvalIsValid: false)
            == .notExecutable)
        #expect(CommandStatus.evaluate(file: file, header: good, approval: nil, approvalIsValid: false)
            == .needsApproval)
        #expect(
            CommandStatus.evaluate(file: file, header: good, approval: Self.approval("hello"), approvalIsValid: false)
                == .needsApproval,
            "a record whose MAC does not verify is no approval"
        )
        let other = Self.approval("hello", sha256: String(repeating: "b", count: 64))
        #expect(CommandStatus.evaluate(file: file, header: good, approval: other, approvalIsValid: true)
            == .changedSinceApproval)
    }

    @Test("Words, details, MCP values and run-time failures")
    func statusText() {
        // swiftlint:disable:next large_tuple
        let cases: [(CommandStatus, String, String?, RunCommandErrorCode?)] = [
            (.ready, "Ready", "ready", nil),
            (.needsApproval, "Needs approval", "needs_approval", .notApproved),
            (.changedSinceApproval, "Changed since approval", "changed", .changed),
            (.notExecutable, "Not executable", "not_executable", .notExecutable),
            (.invalid(line: 5, message: "unknown key “timout”."), "Invalid", "invalid", .invalid),
            (.missing, "Missing", nil, .unknown),
        ]
        for (status, word, mcp, code) in cases {
            #expect(status.word == word)
            #expect(status.mcpValue == mcp)
            #expect(status.failure(slug: "x")?.code == code)
            #expect(status.isReady == (status == .ready))
        }
        #expect(CommandStatus.invalid(line: 5, message: "unknown key “timout”.").detail
            == "Line 5: unknown key “timout”.")
        #expect(CommandStatus.invalid(line: nil, message: "Missing “# sereno: name = …”.").detail
            == "Missing “# sereno: name = …”.")
        #expect(CommandStatus.ready.detail == nil)
        #expect(CommandStatus.invalid(line: 5, message: "m").failure(slug: "x")?.message
            == "“x” has an invalid header (line 5).")
    }

    @Test("The snapshot splits commands from other files, joins approvals, sorts and drops hidden files")
    func snapshot() throws {
        let files = [
            Self.file("zeta"),
            Self.file(".DS_Store"),
            Self.file("speedtest.sh"),
            Self.file("hello"),
            Self.file("link", kind: .symbolicLink),
            Self.file("big", "", sha256: nil),
        ]
        var bigFile = files[5]
        bigFile.size = Int64(CommandHeader.maxFileBytes) + 1
        bigFile.contents = nil
        let listing = [files[0], files[1], files[2], files[3], files[4], bigFile]
        let since = Date(timeIntervalSince1970: 100)
        let snapshot = CommandCatalogSnapshot.make(
            folder: URL(fileURLWithPath: "/tmp/scripts"),
            folderExists: true,
            files: listing,
            approvals: [Self.approval("hello", sha256: "stale"), Self.approval("hello"), Self.approval("zeta")],
            approvalIsValid: { $0.slug == "hello" },
            runStates: ["hello": .running(since: since)]
        )
        #expect(snapshot.available)
        #expect(snapshot.commands.map(\.slug) == ["big", "hello", "zeta"])
        #expect(snapshot.otherFiles == [
            OtherScriptFile(name: "link", reason: .link),
            OtherScriptFile(name: "speedtest.sh", reason: .hasExtension(suggestedName: "speedtest")),
        ])
        #expect(snapshot.otherFiles.map(\.id) == ["link", "speedtest.sh"])
        let hello = try #require(snapshot.command("hello"))
        #expect(hello.status == .ready)
        #expect(hello.displayName == "Hello")
        #expect(hello.id == "hello")
        #expect(hello.approval == CommandApprovalSummary(sha256: Self.sha, approvedAt: Date(timeIntervalSince1970: 0)))
        #expect(hello.runState == .running(since: since))
        #expect(hello.runState.isBusy)
        #expect(snapshot.status(of: "zeta") == .needsApproval)
        #expect(snapshot.command("zeta")?.approval == nil)
        #expect(snapshot.status(of: "big")
            == .invalid(
                line: nil,
                message: "Larger than 256 KB. Keep the script small and have it run the real program."
            ))
        #expect(snapshot.command("big")?.displayName == "big")
        #expect(snapshot.status(of: "nope") == .missing)
        #expect(!CommandRunState.idle.isBusy)
        #expect(CommandRunState.abandoned(timedOutAt: since).isBusy)
        #expect(CommandCatalogSnapshot.unavailable == CommandCatalogSnapshot(available: false))
    }

    @Test("A regular file without contents that is not too large reads as not text")
    func noContents() {
        var file = Self.file("hello")
        file.contents = nil
        let listing = CommandListing.make(file: file, approval: nil, approvalIsValid: false)
        #expect(listing.status == .invalid(
            line: nil,
            message: "Not text. Put a small script here that runs the program."
        ))
        #expect(listing.lint.isEmpty)
    }

    @Test("Approval MAC input and whole-second timestamps")
    func approvalRecord() async {
        let at = Date(timeIntervalSince1970: 1_764_948_600.75)
        #expect(CommandApprovalRecord.wholeSeconds(at) == Date(timeIntervalSince1970: 1_764_948_600))
        #expect(CommandApprovalRecord.timestampText(at) == "2025-12-05T15:30:00Z")
        let record = CommandApprovalRecord(
            slug: "hello", sha256: Self.sha, approvedAt: CommandApprovalRecord.wholeSeconds(at),
            content: Data("x".utf8),
            mac: "m"
        )
        #expect(record.macMessage == Data(("v1\nhello\n" + Self.sha + "\n2025-12-05T15:30:00Z").utf8))
        let duplicate = InMemoryCommandApprovalStore([Self.approval("hello"), record])
        #expect(await duplicate.commandApproval(slug: "hello") == record, "the last record of a slug wins")
        let store = InMemoryCommandApprovalStore([Self.approval("b"), record])
        #expect(await store.commandApprovals().map(\.slug) == ["b", "hello"])
        #expect(await store.commandApproval(slug: "hello") == record)
        await store.saveCommandApproval(Self.approval("hello", sha256: "c"))
        #expect(await store.commandApproval(slug: "hello")?.sha256 == "c")
        await store.revokeCommandApproval(slug: "hello")
        await store.revokeCommandApproval(slug: "never")
        #expect(await store.commandApproval(slug: "hello") == nil)
    }

    @Test("ScriptRunResult and ScriptFile helpers")
    func hostValues() {
        let result = ScriptRunResult(runID: UUID(), outcome: .timedOut, startedAt: Date(), duration: 1.2345)
        #expect(result.durationMs == 1235)
        let request = ScriptRunRequest(name: "hello", expectedSHA256: Self.sha, arguments: [], timeoutSeconds: 5)
        #expect(request.limits == .standard)
        #expect(ScriptFile.Kind.symbolicLink.rawValue == "link")
        #expect(ScriptExit(succeeded: false, exitStatus: 2).identityChanged == false)
    }

    // MARK: - Lint

    @Test("The speed-test wrapper lints clean and names its program")
    func lintClean() {
        let data = CommandFixture.data(CommandFixture.speedtest)
        #expect(CommandLint.warnings(data).isEmpty)
        #expect(CommandLint.execPaths(data) == ["/opt/homebrew/bin/speedtest"])
    }

    @Test("Lint warnings, each once, in a fixed order", arguments: [
        ("eval \"$1\"", [CommandLintWarning.usesEval]),
        ("x=1; eval $x", [.usesEval]),
        ("/bin/sh -c \"$1\"", [.usesShellDashC("sh")]),
        ("bash -c 'echo'", [.usesShellDashC("bash")]),
        ("zsh -c x", [.usesShellDashC("zsh")]),
        ("exec /usr/bin/x $@", [.unquotedArguments]),
        ("exec /usr/bin/x $*", [.unquotedArguments]),
        ("exec /usr/bin/x ${@}", [.unquotedArguments]),
        ("exec /usr/bin/x \"${@}\"", []),
        ("exec /usr/bin/x \"$*\"", []),
        ("exec speedtest \"$@\"", [.relativeExec]),
        ("exec -a name speedtest", [.relativeExec]),
        ("exec \"$PROG\" \"$@\"", []),
        ("evaluate --flag", []),
        ("echo $@x", [.unquotedArguments]),
    ])
    func lint(body: String, expected: [CommandLintWarning]) {
        let data = Data(("#!/bin/zsh\n# sereno: name = X\n# eval in a comment is fine\n" + body + "\n").utf8)
        #expect(CommandLint.warnings(data) == expected, "\(body)")
    }

    @Test("Lint messages and exec paths")
    func lintMessages() {
        #expect(CommandLintWarning.usesEval.message == "Uses eval: arguments could run as code.")
        #expect(CommandLintWarning.usesShellDashC("sh").message == "Uses sh -c: arguments could run as code.")
        #expect(CommandLintWarning.unquotedArguments.message == "$@ is not quoted: write \"$@\".")
        #expect(CommandLintWarning.relativeExec.message == "Runs a program without a full path.")
        let text = "#!/bin/zsh\nexec '/a/b' x; exec /a/b; exec \"/c/d\"; exec /e/f\n"
        #expect(CommandLint.execPaths(Data(text.utf8)) == ["/a/b", "/c/d"])
        #expect(CommandLint.execPaths(Data(text.utf8), limit: 5) == ["/a/b", "/c/d", "/e/f"])
        #expect(CommandLint.warnings(Data([0xFF])).isEmpty)
    }
}
