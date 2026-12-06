// RunCommandError — the Run Command error codes and their D-167 messages (ADR 0042 §2).

/// Every error a Run Command step can fail with (ADR 0042 §2 table). The raw value is the stable `code` of the
/// error event.
public enum RunCommandErrorCode: String, CaseIterable, Sendable, Hashable {
    /// The bridge did not load or lacks the v6 members.
    case unavailable = "command_unavailable"
    /// No valid file with that slug.
    case unknown = "command_unknown"
    /// No (valid) approval for this file.
    case notApproved = "command_not_approved"
    /// The file's SHA-256 differs from the approved one.
    case changed = "command_changed"
    /// The owner execute bit is off.
    case notExecutable = "command_not_executable"
    /// The header does not parse.
    case invalid = "command_invalid"
    /// A value fails its type or rules.
    case paramInvalid = "command_param_invalid"
    /// A credential reference or placeholder in a parameter (ADR 0026 §4).
    case credentialMisuse = "credential_misuse"
    /// The same command is still running, including an abandoned run that has not exited.
    case busy = "command_busy"
    /// No exit within the effective timeout.
    case timeout = "command_timeout"
    /// The completion handler reported an error.
    case failed = "command_failed"
    /// `output = json` and stdout is not one JSON value.
    case outputInvalid = "command_output_invalid"
    /// stdout passed 1 MiB.
    case outputTooLarge = "command_output_too_large"
    /// File identity changed between the pre- and post-run checks; output dropped, approval revoked.
    case changedDuringRun = "command_changed_during_run"
}

/// A failed Run Command step: the code, the D-167 message and, when the script ran, the run facts that go into the
/// error object (ADR 0042 §2). Messages name the slug, a parameter id and numbers only, never a value or output.
public struct RunCommandFailure: Error, Sendable, Hashable {
    public var code: RunCommandErrorCode
    public var message: String
    /// The exit status when a run happened and it is known.
    public var exitCode: Int?
    /// The stderr tail (last 8 KiB) when a run happened.
    public var stderr: String?
    public var stderrTruncated: Bool?
    /// The run's wall time when a run happened.
    public var durationMs: Int?

    public init(
        code: RunCommandErrorCode,
        message: String,
        exitCode: Int? = nil,
        stderr: String? = nil,
        stderrTruncated: Bool? = nil,
        durationMs: Int? = nil
    ) {
        self.code = code
        self.message = message
        self.exitCode = exitCode
        self.stderr = stderr
        self.stderrTruncated = stderrTruncated
        self.durationMs = durationMs
    }

    /// The `ActionError` the executor throws: `exit_code`, `stderr`, `stderr_truncated` and `duration_ms` join the
    /// error object when a run happened (`exit_code` is `null` when the status is unknown).
    public var actionError: ActionError {
        guard let durationMs else { return ActionError(code: code.rawValue, message: message) }
        var details: [String: JSONValue] = [
            "exit_code": exitCode.map { .number(Double($0)) } ?? .null,
            "duration_ms": .number(Double(durationMs)),
        ]
        if let stderr {
            details["stderr"] = .string(stderr)
            details["stderr_truncated"] = .bool(stderrTruncated ?? false)
        }
        return ActionError(code: code.rawValue, message: message, details: details)
    }

    // MARK: - D-167 messages

    public static func unavailable() -> Self {
        Self(code: .unavailable, message: "Run Command needs Sereno's macOS helper, which didn't load.")
    }

    public static func unknown(_ slug: String) -> Self {
        Self(code: .unknown, message: "No script “\(slug)” in Sereno's scripts folder.")
    }

    public static func notApproved(_ slug: String) -> Self {
        Self(code: .notApproved, message: "“\(slug)” needs your approval in Settings › Commands.")
    }

    public static func changed(_ slug: String) -> Self {
        Self(
            code: .changed,
            message: "“\(slug)” changed since you approved it. Approve it again in Settings › Commands."
        )
    }

    public static func notExecutable(_ slug: String) -> Self {
        Self(code: .notExecutable, message: "“\(slug)” is not executable. Run chmod +x on it.")
    }

    public static func invalid(_ slug: String, line: Int?) -> Self {
        let suffix = line.map { " (line \($0))" } ?? ""
        return Self(code: .invalid, message: "“\(slug)” has an invalid header\(suffix).")
    }

    /// `command_param_invalid` or `credential_misuse` from a parameter check.
    public static func parameter(_ error: CommandArgumentError) -> Self {
        Self(code: error.code, message: error.message)
    }

    public static func credentialMisuse() -> Self {
        Self(code: .credentialMisuse, message: CommandParamRule.credential.message)
    }

    public static func busy(_ slug: String) -> Self {
        Self(code: .busy, message: "“\(slug)” is still running from an earlier run.")
    }

    public static func timeout(
        _ slug: String,
        seconds: Double,
        durationMs: Int,
        stderr: String,
        truncated: Bool
    ) -> Self {
        let limit = CommandArguments.decimalText(seconds)
        return Self(
            code: .timeout,
            message: "“\(slug)” didn't finish within \(limit) s. It may still be running.",
            stderr: stderr, stderrTruncated: truncated, durationMs: durationMs
        )
    }

    public static func failed(
        _ slug: String,
        exitCode: Int?,
        durationMs: Int,
        stderr: String,
        truncated: Bool
    ) -> Self {
        let message = exitCode.map { "“\(slug)” exited with code \($0)." } ?? "“\(slug)” failed."
        return Self(
            code: .failed, message: message, exitCode: exitCode,
            stderr: stderr, stderrTruncated: truncated, durationMs: durationMs
        )
    }

    public static func outputInvalid(
        _ slug: String,
        exitCode: Int?,
        durationMs: Int,
        stderr: String,
        truncated: Bool
    ) -> Self {
        Self(
            code: .outputInvalid, message: "“\(slug)” printed something that isn't JSON.", exitCode: exitCode,
            stderr: stderr, stderrTruncated: truncated, durationMs: durationMs
        )
    }

    public static func outputTooLarge(
        _ slug: String,
        exitCode: Int?,
        durationMs: Int,
        stderr: String,
        truncated: Bool
    ) -> Self {
        Self(
            code: .outputTooLarge, message: "“\(slug)” printed more than 1 MB.", exitCode: exitCode,
            stderr: stderr, stderrTruncated: truncated, durationMs: durationMs
        )
    }

    public static func changedDuringRun(_ slug: String, durationMs: Int) -> Self {
        Self(
            code: .changedDuringRun,
            message: "“\(slug)” changed while it ran. Its output was discarded and its approval revoked.",
            durationMs: durationMs
        )
    }
}
