// AppRuntime+Commands — Settings › Commands' and the inspector's calls (ADR 0042 §7, §10).
//
// Wave 1: services. The wave 0 stubs below compile against the final API: the catalog reads the folder through the
// injected `CommandHost` without approvals, and nothing that changes state is implemented. The real version keeps a
// `CommandCatalog` actor in `RuntimeSystem`, verifies approvals with `CommandApprovals` (HMAC-SHA256, Keychain key
// `sereno.commands.approval-key`) over FlowStore's `CommandApprovalStore`, and publishes `.commandsChanged`.

import FlowEngine
import Foundation

extension AppRuntime: CommandsService {
    public func commandCatalog() async -> CommandCatalogSnapshot {
        // Wave 1: services — join stored approvals (MAC-checked) and the catalog's run states.
        guard await commandHost.isAvailable() else { return .unavailable }
        return await CommandCatalogSnapshot.make(
            folder: commandHost.scriptsFolder(),
            folderExists: commandHost.scriptsFolderExists(),
            files: commandHost.listScripts(),
            approvals: [],
            approvalIsValid: { _ in false }
        )
    }

    public func approveCommand(slug _: String, sha256 _: String) async throws -> CommandApprovalOutcome {
        // Wave 1: services.
        throw AppRuntimeError.notRunning
    }

    public func revokeCommandApproval(slug _: String) async throws {
        // Wave 1: services.
        throw AppRuntimeError.notRunning
    }

    public func approvedCommandContent(slug _: String) async -> Data? {
        // Wave 1: services.
        nil
    }

    public func testRunCommand(slug _: String, params _: [String: JSONValue]) async -> CommandTestRunResult {
        // Wave 1: services.
        let failure = RunCommandFailure.unavailable()
        return CommandTestRunResult(error: RunError(code: failure.code.rawValue, message: failure.message))
    }

    public func revealCommand(slug: String) async {
        await commandHost.reveal(name: slug)
    }

    public func openScriptsFolder() async {
        await commandHost.openFolder()
    }
}
