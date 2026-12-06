// AppRuntime+Commands — Settings › Commands' and the inspector's calls (ADR 0042 §7, §10).
//
// Everything goes through the runtime's `CommandCatalog` (`Commands/CommandCatalog.swift`): it scans through the
// injected `CommandHost`, verifies approvals with `CommandApprovals` (HMAC-SHA256, the Keychain key) over the
// attached `CommandApprovalStore`, keeps the busy and abandoned sets and publishes `.commandsChanged`. No MCP tool
// reaches the members that change state (ADR 0042 §9).

import FlowEngine
import Foundation

extension AppRuntime: CommandsService {
    /// The app's approval key store: the data-protection Keychain, service `<bundle id>.commands` (ADR 0042 §8).
    public static func keychainCommandApprovalKeys() -> any CommandApprovalKeyStore {
        #if canImport(Security)
            KeychainCommandApprovalKeyStore()
        #else
            InMemoryCommandApprovalKeyStore()
        #endif
    }

    public func commandCatalog() async -> CommandCatalogSnapshot {
        await commands.snapshot()
    }

    public func approveCommand(slug: String, sha256: String) async throws -> CommandApprovalOutcome {
        try await commands.approve(slug: slug, sha256: sha256)
    }

    public func revokeCommandApproval(slug: String) async throws {
        try await commands.revoke(slug: slug)
    }

    public func approvedCommandContent(slug: String) async -> Data? {
        await commands.approvedContent(slug)
    }

    public func testRunCommand(slug: String, params: [String: JSONValue]) async -> CommandTestRunResult {
        let invocation = await commands.invoke(slug: slug, values: params, stepTimeoutSeconds: nil)
        switch invocation.result {
        case let .success(event):
            return CommandTestRunResult(event: event, arguments: invocation.arguments)
        case let .failure(failure):
            let error = failure.actionError
            return CommandTestRunResult(
                error: RunError(code: error.code, message: error.message, details: error.details),
                arguments: invocation.arguments
            )
        }
    }

    public func revealCommand(slug: String) async {
        await commandHost.reveal(name: slug)
    }

    public func openScriptsFolder() async {
        await commandHost.openFolder()
    }

    /// The diagnostics `commands` block: counts only (ADR 0042 §6).
    func commandsSection() async -> DiagnosticsReport.CommandsSummary {
        await commands.counts()
    }
}
