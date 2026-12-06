// RunCommandExecutor — the Run Command action (ADR 0042 §2, §3, §5, §6).
//
// Decodes the config, refuses a credential in any parameter (`credential_misuse`), renders each parameter as a typed
// value (ADR 0022), then hands the run to the `CommandCatalog`, which looks the command up, checks its status and
// approval, builds argv with `CommandArguments.build(spec:values:)`, enforces one run per command and four at once,
// runs it through the `CommandHost` and maps the result. The catalog logs the one line per run; nothing here logs.

import FlowEngine
import Foundation
import Synchronization

/// Executes `run_command` actions (ADR 0042 §2). Emits `{ command, params, exit_code, output, stderr,
/// stderr_truncated, duration_ms, started_at, file_sha256 }`; fails with a ``RunCommandErrorCode``.
public struct RunCommandExecutor: ActionExecutor {
    private let catalog: CommandCatalog

    /// An executor over `host` with no approval store: every command reads "Needs approval" (fail closed). The
    /// runtime builds its executor over its own catalog instead.
    public init(host: any CommandHost) {
        catalog = CommandCatalog(host: host, keys: InMemoryCommandApprovalKeyStore())
    }

    init(catalog: CommandCatalog) {
        self.catalog = catalog
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let config = input.action.config
        if !RunCommandConfig.credentialFields(in: config).isEmpty {
            throw RunCommandFailure.credentialMisuse().actionError
        }
        let issues = RunCommandConfig.issues(in: config)
        guard issues.isEmpty, let typed = RunCommandConfig(config: config) else {
            let detail = issues.map { "\($0.field): \($0.message)" }.joined(separator: " ")
            throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: detail)
        }
        var values: [String: JSONValue] = [:]
        for (id, value) in typed.params {
            values[id] = try Template.renderValue(value, context: input.context)
        }
        // Only an explicit `timeout_seconds` lowers the script's own timeout (ADR 0042 §2); `Action.timeoutSeconds`
        // answers 30 s when the key is absent.
        let stepTimeout = config["timeout_seconds"]?.doubleValue
        let catalog = catalog
        let slug = typed.command
        let resolved = values
        // The run continues (and keeps the command busy) if the runner stops waiting; this call returns at once.
        let invocation = try await Self.detached {
            await catalog.invoke(slug: slug, values: resolved, stepTimeoutSeconds: stepTimeout)
        }
        switch invocation.result {
        case let .success(event): return ExecutionResult(output: event)
        case let .failure(failure): throw failure.actionError
        }
    }

    /// Runs `work` in its own task and returns its value, or throws `CancellationError` as soon as the caller is
    /// cancelled (the runner's timeout race waits for its children, so the executor must not hold it up); `work`
    /// keeps going either way.
    static func detached<T: Sendable>(_ work: @escaping @Sendable () async -> T) async throws -> T {
        let gate = ResumeOnce<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.install(continuation)
                Task {
                    let value = await work()
                    gate.resume(with: .success(value))
                }
            }
        } onCancel: {
            gate.resume(with: .failure(CancellationError()))
        }
    }
}

/// Resumes one continuation exactly once, whichever of the work and the cancellation comes first, including a
/// cancellation that arrives before the continuation is installed.
final class ResumeOnce<T: Sendable>: Sendable {
    private enum State {
        case waiting
        case installed(CheckedContinuation<T, any Error>)
        case early(Result<T, any Error>)
        case done
    }

    private let state = Mutex<State>(.waiting)

    func install(_ continuation: CheckedContinuation<T, any Error>) {
        let early: Result<T, any Error>? = state.withLock { state in
            switch state {
            case .waiting:
                state = .installed(continuation)
                return nil
            case let .early(result):
                state = .done
                return result
            case .installed, .done:
                return nil
            }
        }
        if let early {
            continuation.resume(with: early)
        }
    }

    func resume(with result: Result<T, any Error>) {
        let continuation: CheckedContinuation<T, any Error>? = state.withLock { state in
            switch state {
            case .waiting:
                state = .early(result)
                return nil
            case let .installed(continuation):
                state = .done
                return continuation
            case .early, .done:
                return nil
            }
        }
        continuation?.resume(with: result)
    }
}
