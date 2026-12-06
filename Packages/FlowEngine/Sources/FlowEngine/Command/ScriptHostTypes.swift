// ScriptHostTypes — the values that cross FlowServices' `CommandHost` seam (ADR 0042 §3).
//
// FlowEngine owns the values; the protocol is FlowServices' `CommandHost`, implemented by the App's
// `BridgeCommandHost` over the macOSBridge v6 members and by `FakeCommandHost` in tests.

import Foundation

/// One entry of the scripts folder as the bridge saw it (`lstat`, then `open(O_NOFOLLOW)` + `fstat` + read + SHA-256
/// of the same descriptor; ADR 0042 §3).
public struct ScriptFile: Sendable, Hashable {
    /// The entry's file type from `lstat`.
    public enum Kind: String, Sendable, Hashable {
        case regular
        case symbolicLink = "link"
        case directory
        case other
    }

    /// The directory entry's name (the slug, when it is a command).
    public var name: String
    public var kind: Kind
    /// `S_IXUSR`.
    public var ownerExecutable: Bool
    /// `st_size`, in bytes.
    public var size: Int64
    /// `st_mtimespec`.
    public var modifiedAt: Date?
    /// `st_ino`.
    public var inode: UInt64
    /// `st_dev`.
    public var device: UInt64
    /// Lowercase hex SHA-256 of the whole file; `nil` when not a regular file, too large or unreadable.
    public var sha256: String?
    /// The file's bytes; `nil` when not a regular file, over ``CommandHeader/maxFileBytes`` or unreadable.
    public var contents: Data?

    public init(
        name: String,
        kind: Kind,
        ownerExecutable: Bool,
        size: Int64,
        modifiedAt: Date? = nil,
        inode: UInt64 = 0,
        device: UInt64 = 0,
        sha256: String? = nil,
        contents: Data? = nil
    ) {
        self.name = name
        self.kind = kind
        self.ownerExecutable = ownerExecutable
        self.size = size
        self.modifiedAt = modifiedAt
        self.inode = inode
        self.device = device
        self.sha256 = sha256
        self.contents = contents
    }

    /// Over the 256 KiB a command file may have.
    public var isTooLarge: Bool {
        size > Int64(CommandHeader.maxFileBytes)
    }
}

/// One request to run a script (ADR 0042 §3, §6). The host refuses before starting when the name fails the slug
/// rule, the entry is not a regular owner-executable file or its SHA-256 differs from `expectedSHA256`.
public struct ScriptRunRequest: Sendable, Hashable {
    /// Identifies the run for ``ScriptRunResult/runID`` and FlowServices' `CommandHost.exited(runID:)`.
    public var runID: UUID
    /// The command slug (the file name).
    public var name: String
    /// The approved hash; the bridge re-hashes its own `O_NOFOLLOW` descriptor and refuses on a mismatch.
    public var expectedSHA256: String
    /// The argv from ``CommandArguments/build(spec:values:)``.
    public var arguments: [String]
    /// The effective timeout in seconds (``CommandSpec/effectiveTimeout(stepTimeoutSeconds:)``).
    public var timeoutSeconds: Double
    public var limits: CommandOutputLimits

    public init(
        runID: UUID = UUID(),
        name: String,
        expectedSHA256: String,
        arguments: [String],
        timeoutSeconds: Double,
        limits: CommandOutputLimits = .standard
    ) {
        self.runID = runID
        self.name = name
        self.expectedSHA256 = expectedSHA256
        self.arguments = arguments
        self.timeoutSeconds = timeoutSeconds
        self.limits = limits
    }
}

/// What a host reports for one run request. The host returns when the script completes or the timeout passes,
/// whichever is first; after a timeout it keeps the task until its completion handler fires, and FlowServices'
/// `CommandHost.exited(runID:)` returns then (ADR 0042 §6 "abandoned set").
public struct ScriptRunResult: Sendable, Hashable {
    public enum Outcome: Sendable, Hashable {
        /// The completion handler fired before the timeout.
        case completed(ScriptExit)
        /// Refused before starting; the code is `command_unknown`, `command_not_executable`, `command_changed`
        /// (hash mismatch) or `command_invalid` (name fails the slug rule).
        case refused(RunCommandErrorCode)
        /// No completion within `timeoutSeconds`; both read ends were closed and the script may still be running.
        case timedOut
        /// The bridge is missing or lacks the v6 members.
        case unavailable
    }

    public var runID: UUID
    public var outcome: Outcome
    /// stdout as read, at most `limits.stdoutBytes`.
    public var stdout: Data
    /// More stdout came than the cap (`command_output_too_large`).
    public var stdoutOverflowed: Bool
    /// The last `limits.stderrTailBytes` of stderr.
    public var stderrTail: Data
    /// More stderr came than the tail keeps.
    public var stderrTruncated: Bool
    /// When the task was started (or the request refused).
    public var startedAt: Date
    /// Wall time from start to completion or timeout, in seconds.
    public var duration: TimeInterval

    public init(
        runID: UUID,
        outcome: Outcome,
        stdout: Data = Data(),
        stdoutOverflowed: Bool = false,
        stderrTail: Data = Data(),
        stderrTruncated: Bool = false,
        startedAt: Date,
        duration: TimeInterval = 0
    ) {
        self.runID = runID
        self.outcome = outcome
        self.stdout = stdout
        self.stdoutOverflowed = stdoutOverflowed
        self.stderrTail = stderrTail
        self.stderrTruncated = stderrTruncated
        self.startedAt = startedAt
        self.duration = duration
    }

    /// `duration` in whole milliseconds.
    public var durationMs: Int {
        Int((duration * 1000).rounded())
    }
}

/// How a started script ended, from `NSUserUnixTask`'s completion handler plus the bridge's post-run `lstat`.
public struct ScriptExit: Sendable, Hashable {
    /// The handler's error was `nil` ("completed normally").
    public var succeeded: Bool
    /// The exit status when derivable (``CommandExitStatus/parse(failureReason:)``), else `nil`.
    public var exitStatus: Int?
    /// The `NSError` domain and code when the handler reported one.
    public var errorDomain: String?
    public var errorCode: Int?
    /// Device, inode, size, mtime or ctime differ between the pre-run `fstat` and the post-run `lstat`
    /// (`command_changed_during_run`: output dropped, approval revoked).
    public var identityChanged: Bool

    public init(
        succeeded: Bool,
        exitStatus: Int? = nil,
        errorDomain: String? = nil,
        errorCode: Int? = nil,
        identityChanged: Bool = false
    ) {
        self.succeeded = succeeded
        self.exitStatus = exitStatus
        self.errorDomain = errorDomain
        self.errorCode = errorCode
        self.identityChanged = identityChanged
    }
}
