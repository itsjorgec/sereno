// CommandsService — what Settings › Commands and the inspector call (ADR 0042 §7, §10; D-163 to D-166).
//
// `AppRuntime` conforms (`Runtime/AppRuntime+Commands.swift`). There is deliberately no MCP path to any member
// that changes state: MCP's `list_commands` reads ``CommandsService/commandCatalog()`` only (ADR 0042 §9, a test
// asserts the MCP handlers never reach `approveCommand`).

import FlowEngine
import Foundation

/// The result of ``CommandsService/approveCommand(slug:sha256:)``.
public enum CommandApprovalOutcome: Sendable, Hashable {
    /// Stored; the row as it now reads (Ready unless the execute bit or the header says otherwise).
    case approved(CommandListing)
    /// The file's hash is no longer the one the sheet showed (D-165 "The file changed while you were reviewing it.
    /// Review it again."). Nothing was stored.
    case fileChanged
    /// No command file with that slug any more.
    case notFound
    /// The header is invalid, so there is nothing to approve. Nothing was stored.
    case notApprovable(CommandStatus)
}

/// A Settings test run (D-164 "Test run"): the event a step would emit, or its error, and the argv passed.
public struct CommandTestRunResult: Sendable, Hashable {
    /// The emitted event on success (ADR 0042 §2 "Emits").
    public var event: JSONValue?
    /// The step error on failure (code, D-167 message, and the run facts in `details`).
    public var error: RunError?
    /// The argv as passed; empty when the run was refused before building it.
    public var arguments: [String]

    public init(event: JSONValue? = nil, error: RunError? = nil, arguments: [String] = []) {
        self.event = event
        self.error = error
        self.arguments = arguments
    }
}

/// The runtime's command surface for FlowUI (ADR 0042 §7, §10). Every member rescans the folder through the
/// `CommandHost` first, so the UI never acts on a stale listing (the bridge re-hashes before a run anyway).
public protocol CommandsService: Sendable {
    /// Rescans the folder and joins approvals and run states (D-163: on pane appear and app activation).
    func commandCatalog() async -> CommandCatalogSnapshot
    /// Stores an approval for `slug` at exactly `sha256` (the hash the D-165 sheet displayed). The caller has
    /// already passed `HostServices.authenticateOwner(reason:)`; this never prompts. Re-reads the file and refuses
    /// with ``CommandApprovalOutcome/fileChanged`` if the hash moved. Posts `RuntimeEvent.commandsChanged`.
    func approveCommand(slug: String, sha256: String) async throws -> CommandApprovalOutcome
    /// Removes the approval of `slug` (no prompt: it removes power, ADR 0042 §7). Posts `commandsChanged`.
    func revokeCommandApproval(slug: String) async throws
    /// The approved bytes of `slug` for "Review changes…" (D-165), or `nil` without a valid approval.
    func approvedCommandContent(slug: String) async -> Data?
    /// Runs a Ready command for real with literal `params` (D-164 "Test run"); one run per command app-wide, so a
    /// busy command fails `command_busy`. Never stored as run history.
    func testRunCommand(slug: String, params: [String: JSONValue]) async -> CommandTestRunResult
    /// Reveal in Finder (D-164 row menu).
    func revealCommand(slug: String) async
    /// "Open Scripts Folder" (D-163).
    func openScriptsFolder() async
}
