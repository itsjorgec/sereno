// CommandHost — the seam to the process that can touch the scripts folder (ADR 0042 §3).
//
// FlowServices never starts a process (ADR 0016 as amended by ADR 0042 §3). The App's `BridgeCommandHost` implements
// this over the macOSBridge v6 members (`App/macOSBridge/ScriptsFolder.swift`, the one file allowed
// `NSUserUnixTask`); tests use `FakeCommandHost`; previews and `swift test` without a host get
// `UnavailableCommandHost`.

import FlowEngine
import Foundation

/// What Run Command, Settings › Commands and MCP `list_commands` need from the host (ADR 0042 §3). Implementations
/// never log parameter values, argv, stdout, stderr or file contents (ADR 0042 §9 "Logging rules").
public protocol CommandHost: Sendable {
    /// The bridge loaded with the v6 members. `false` makes every run `command_unavailable`.
    func isAvailable() async -> Bool
    /// `FileManager.url(for: .applicationScriptsDirectory, …, create: false)` from the bridge; `nil` without it.
    func scriptsFolder() async -> URL?
    /// Whether the folder exists (the app never creates it, ADR 0042 open question 4).
    func scriptsFolderExists() async -> Bool
    /// One ``ScriptFile`` per directory entry (hidden ones included; the catalog drops them). Empty when the folder
    /// is missing or the bridge is not available.
    func listScripts() async -> [ScriptFile]
    /// One entry re-read through an `O_NOFOLLOW` descriptor (approval re-checks the hash the sheet showed); `nil`
    /// when there is no such entry.
    func readScript(name: String) async -> ScriptFile?
    /// Runs a script. Returns when it completes or `request.timeoutSeconds` passes, whichever is first (the host
    /// owns the pipes and the caps of `request.limits`, ADR 0042 §6). A refusal returns at once.
    func run(_ request: ScriptRunRequest) async -> ScriptRunResult
    /// Returns once the run `runID` has really exited: at once for an unknown or finished run, else when the
    /// completion handler of a timed-out (abandoned) run fires. The catalog keeps the command busy until then.
    func exited(runID: UUID) async
    /// Shows the entry in Finder (`NSWorkspace.activateFileViewerSelecting`).
    func reveal(name: String) async
    /// Opens the folder in Finder (`NSWorkspace.open`).
    func openFolder() async
}

/// No bridge: previews, `swift test` and an AppKit bundle older than v6 (ADR 0028 §3). Every run is
/// `command_unavailable`.
public struct UnavailableCommandHost: CommandHost {
    public init() {}

    public func isAvailable() async -> Bool {
        false
    }

    public func scriptsFolder() async -> URL? {
        nil
    }

    public func scriptsFolderExists() async -> Bool {
        false
    }

    public func listScripts() async -> [ScriptFile] {
        []
    }

    public func readScript(name _: String) async -> ScriptFile? {
        nil
    }

    public func run(_ request: ScriptRunRequest) async -> ScriptRunResult {
        ScriptRunResult(runID: request.runID, outcome: .unavailable, startedAt: Date())
    }

    public func exited(runID _: UUID) async {}

    public func reveal(name _: String) async {}

    public func openFolder() async {}
}
