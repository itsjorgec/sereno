// CommandsPreview — invented scripts for the Settings › Commands previews: a fixed catalog served by a service that
// changes nothing, so a preview never reaches the runtime, the folder or the Keychain.

import FlowEngine
import FlowServices
import Foundation

enum CommandsPreview {
    static let folder = URL(fileURLWithPath: "/Users/someone/Library/Application Scripts/com.example.sereno")

    static let helloText = """
    #!/bin/zsh
    # sereno: name = Hello
    # sereno: description = Prints the time as JSON
    # sereno: output = json
    exec /bin/date -u '+{"utc":"%Y-%m-%dT%H:%M:%SZ"}'
    """

    static let lampText = """
    #!/bin/zsh
    # sereno: name = Living Room Lamp report
    # sereno: description = Asks the lamp's bridge for its power use
    # sereno: output = json
    # sereno: timeout = 30
    # sereno: param room = enum(living_room|kitchen), default living_room
    # sereno: param samples = integer, min 1, max 10, flag --samples=
    exec /opt/homebrew/bin/lampctl report --json "$@"
    """

    static let lampApprovedText = """
    #!/bin/zsh
    # sereno: name = Living Room Lamp report
    # sereno: output = json
    exec /opt/homebrew/bin/lampctl report --json "$@"
    """

    static let brokenText = """
    #!/usr/bin/env zsh
    # sereno: name = Beach House backup
    exec rsync -a ~/Beach ~/Backup
    """

    /// A regular file with `text` as its contents and a made-up hash.
    static func file(_ name: String, _ text: String, executable: Bool = true, sha: String) -> ScriptFile {
        let data = Data(text.utf8)
        return ScriptFile(
            name: name, kind: .regular, ownerExecutable: executable, size: Int64(data.count),
            modifiedAt: Date(timeIntervalSinceReferenceDate: 786_000_000), sha256: sha, contents: data
        )
    }

    static func approval(_ slug: String, sha: String) -> CommandApprovalRecord {
        CommandApprovalRecord(
            slug: slug, sha256: sha, approvedAt: Date(timeIntervalSinceReferenceDate: 786_000_100),
            content: Data(), mac: ""
        )
    }

    static func snapshot(empty: Bool = false) -> CommandCatalogSnapshot {
        guard !empty else { return CommandCatalogSnapshot(available: true, folder: folder, folderExists: true) }
        let helloSHA = String(repeating: "3f2a9c4d", count: 8)
        let lampSHA = String(repeating: "a1b2c3d4", count: 8)
        return CommandCatalogSnapshot.make(
            folder: folder,
            folderExists: true,
            files: [
                file("hello", helloText, sha: helloSHA),
                file("lamp_report", lampText, sha: lampSHA),
                file("beach_backup", brokenText, sha: String(repeating: "0", count: 64)),
                file("notes", helloText, executable: false, sha: String(repeating: "1", count: 64)),
                ScriptFile(name: "speedtest.sh", kind: .regular, ownerExecutable: true, size: 120),
                ScriptFile(name: "old", kind: .directory, ownerExecutable: true, size: 0),
            ],
            approvals: [
                approval("hello", sha: helloSHA),
                approval("lamp_report", sha: String(repeating: "9", count: 64)),
            ],
            approvalIsValid: { _ in true }
        )
    }

    @MainActor
    static func model(empty: Bool = false) -> CommandsModel {
        let model = CommandsModel(
            service: PreviewCommandsService(snapshot: snapshot(empty: empty)),
            authenticate: { _ in false },
            canAuthenticate: { true }
        )
        Task { await model.refresh() }
        return model
    }

    static func review(change: Bool) -> CommandApprovalReview {
        let text = change ? lampText : helloText
        let diff = change ? CommandLineDiff.unified(
            old: CommandLineDiff.lines(Data(lampApprovedText.utf8)), new: CommandLineDiff.lines(Data(text.utf8))
        ) : nil
        return CommandApprovalReview(
            slug: change ? "lamp_report" : "hello",
            name: change ? "Living Room Lamp report" : "Hello",
            sha256: String(repeating: "3f2a9c4d", count: 8),
            text: text,
            execPaths: CommandLint.execPaths(Data(text.utf8)),
            diff: diff
        )
    }

    static func testRequest() -> CommandTestRequest? {
        guard case let .valid(spec) = CommandHeader.parse(Data(lampText.utf8)) else { return nil }
        return CommandTestRequest(slug: "lamp_report", name: spec.name, drafts: spec.params.map(CommandParamDraft.init))
    }
}

/// Serves one fixed snapshot; every change is refused and nothing runs.
struct PreviewCommandsService: CommandsService {
    let snapshot: CommandCatalogSnapshot

    func commandCatalog() async -> CommandCatalogSnapshot {
        snapshot
    }

    func approveCommand(slug _: String, sha256 _: String) async throws -> CommandApprovalOutcome {
        .notFound
    }

    func revokeCommandApproval(slug _: String) async throws {}

    func approvedCommandContent(slug _: String) async -> Data? {
        Data(CommandsPreview.lampApprovedText.utf8)
    }

    func testRunCommand(slug _: String, params _: [String: JSONValue]) async -> CommandTestRunResult {
        CommandTestRunResult(event: [
            "exit_code": 0, "duration_ms": 31204, "output": ["utc": "2026-12-05T15:30:00Z"],
            "stderr": "", "stderr_truncated": false,
        ])
    }

    func revealCommand(slug _: String) async {}

    func openScriptsFolder() async {}
}
