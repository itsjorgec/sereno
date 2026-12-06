// RunCommandExecutor — the Run Command action (ADR 0042 §2, §3, §5, §6).
//
// Wave 1: services. This is the wave 0 stub: it decodes the config and fails every run. The real executor goes
// through a `CommandCatalog` actor (scan, approval + HMAC check, busy and abandoned sets, the 4-command cap), builds
// argv with `CommandArguments.build(spec:values:)`, runs through `CommandHost.run(_:)`, maps the result with
// `CommandOutput` / `RunCommandFailure`, and logs one line `command: <slug> ok|error <code> <ms>` (slug `.private`).

import FlowEngine
import Foundation

/// Executes `run_command` actions (ADR 0042 §2). Emits `{ command, params, exit_code, output, stderr,
/// stderr_truncated, duration_ms, started_at, file_sha256 }`; fails with a ``RunCommandErrorCode``.
public struct RunCommandExecutor: ActionExecutor {
    private let host: any CommandHost

    public init(host: any CommandHost) {
        self.host = host
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let issues = RunCommandConfig.issues(in: input.action.config)
        guard issues.isEmpty, RunCommandConfig(config: input.action.config) != nil else {
            let detail = issues.map { "\($0.field): \($0.message)" }.joined(separator: " ")
            throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: detail)
        }
        // Wave 1: services — replace with the catalog path above.
        guard await host.isAvailable() else { throw RunCommandFailure.unavailable().actionError }
        throw ActionError(
            code: ActionError.RunnerCode.executorUnavailable,
            message: "Run Command is not available in this build yet."
        )
    }
}
