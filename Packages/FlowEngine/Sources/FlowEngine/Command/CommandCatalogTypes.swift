// CommandCatalogTypes — a command's status and the catalog snapshot Settings, the inspector, the import sheet and
// MCP read (ADR 0042 §4, §7, §10; D-164, D-166, D-168).

import Foundation

/// A command's status; the first failing check wins (ADR 0042 §4 order, then approval; D-164 words).
public enum CommandStatus: Sendable, Hashable {
    case ready
    case needsApproval
    case changedSinceApproval
    case notExecutable
    /// The header (or the file as text) is invalid; `line` is `nil` for a file-level problem.
    case invalid(line: Int?, message: String)
    /// No command file with this slug (a Flow names a slug the folder lacks).
    case missing

    /// Evaluates a regular file whose name is a valid slug (``CommandFileName/classify(name:kind:)`` is `.command`):
    /// the header, then the owner execute bit, then the approval. `approvalIsValid` is FlowServices' HMAC check; a
    /// record whose MAC does not verify counts as no approval.
    public static func evaluate(
        file: ScriptFile,
        header: CommandHeader.Result,
        approval: CommandApprovalRecord?,
        approvalIsValid: Bool
    ) -> CommandStatus {
        if let issue = header.firstIssue {
            return .invalid(line: issue.line, message: issue.message)
        }
        guard file.ownerExecutable else { return .notExecutable }
        guard let approval, approvalIsValid else { return .needsApproval }
        guard let sha = file.sha256, sha == approval.sha256 else { return .changedSinceApproval }
        return .ready
    }

    public var isReady: Bool {
        self == .ready
    }

    /// The D-164 status word.
    public var word: String {
        switch self {
        case .ready: "Ready"
        case .needsApproval: "Needs approval"
        case .changedSinceApproval: "Changed since approval"
        case .notExecutable: "Not executable"
        case .invalid: "Invalid"
        case .missing: "Missing"
        }
    }

    /// The D-164 detail line for `invalid` ("Line 5: unknown key “timout”."), else `nil`.
    public var detail: String? {
        guard case let .invalid(line, message) = self else { return nil }
        return CommandHeaderIssue(line: line, message).text
    }

    /// MCP `list_commands` `status` (ADR 0042 §10); `nil` for `missing`, which MCP never lists.
    public var mcpValue: String? {
        switch self {
        case .ready: "ready"
        case .needsApproval: "needs_approval"
        case .changedSinceApproval: "changed"
        case .notExecutable: "not_executable"
        case .invalid: "invalid"
        case .missing: nil
        }
    }

    /// The step failure this status gives at run time; `nil` when ready.
    public func failure(slug: String) -> RunCommandFailure? {
        switch self {
        case .ready: nil
        case .needsApproval: .notApproved(slug)
        case .changedSinceApproval: .changed(slug)
        case .notExecutable: .notExecutable(slug)
        case let .invalid(line, _): .invalid(slug, line: line)
        case .missing: .unknown(slug)
        }
    }
}

/// Whether a command is running (D-164 "Running…", "Still running").
public enum CommandRunState: Sendable, Hashable {
    case idle
    case running(since: Date)
    /// Timed out and abandoned; busy until its completion handler fires (ADR 0042 §6).
    case abandoned(timedOutAt: Date)

    /// Running or abandoned: a new run fails `command_busy`.
    public var isBusy: Bool {
        self != .idle
    }
}

/// The approval as Settings shows it (D-164 "Approved Dec 5, 3:14 PM · SHA-256 3f2a9c4d1e0b…"); never the MAC.
public struct CommandApprovalSummary: Sendable, Hashable {
    public var sha256: String
    public var approvedAt: Date

    public init(sha256: String, approvedAt: Date) {
        self.sha256 = sha256
        self.approvedAt = approvedAt
    }
}

/// One command row: the file, its parsed header, status, approval, run state and lint (D-164).
public struct CommandListing: Sendable, Hashable, Identifiable {
    public var slug: String
    public var file: ScriptFile
    /// The parsed header when valid.
    public var spec: CommandSpec?
    public var status: CommandStatus
    /// The approval when one exists with a valid MAC (also for `changedSinceApproval`).
    public var approval: CommandApprovalSummary?
    public var runState: CommandRunState
    public var lint: [CommandLintWarning]

    public var id: String {
        slug
    }

    public init(
        slug: String,
        file: ScriptFile,
        spec: CommandSpec?,
        status: CommandStatus,
        approval: CommandApprovalSummary?,
        runState: CommandRunState = .idle,
        lint: [CommandLintWarning] = []
    ) {
        self.slug = slug
        self.file = file
        self.spec = spec
        self.status = status
        self.approval = approval
        self.runState = runState
        self.lint = lint
    }

    /// The header `name`, else the slug (D-169 subtitle, D-165 sheet title).
    public var displayName: String {
        spec?.name ?? slug
    }

    /// Builds the row for a command file: parses the header from `file.contents` (a file without contents is
    /// "too large" or "not text"), lints it and evaluates the status.
    public static func make(
        file: ScriptFile,
        approval: CommandApprovalRecord?,
        approvalIsValid: Bool,
        runState: CommandRunState = .idle
    ) -> CommandListing {
        let header: CommandHeader.Result = if let contents = file.contents {
            CommandHeader.parse(contents)
        } else if file.isTooLarge {
            .invalid([CommandHeaderIssue(line: nil, CommandHeader.tooLargeMessage)])
        } else {
            .invalid([CommandHeaderIssue(line: nil, CommandHeader.notTextMessage)])
        }
        let validApproval = approvalIsValid ? approval : nil
        return CommandListing(
            slug: file.name,
            file: file,
            spec: header.spec,
            status: CommandStatus.evaluate(
                file: file, header: header, approval: approval, approvalIsValid: approvalIsValid
            ),
            approval: validApproval.map { CommandApprovalSummary(sha256: $0.sha256, approvedAt: $0.approvedAt) },
            runState: runState,
            lint: file.contents.map(CommandLint.warnings) ?? []
        )
    }
}

/// A folder entry that is not a command, with its D-164 reason ("Other files").
public struct OtherScriptFile: Sendable, Hashable, Identifiable {
    public var name: String
    public var reason: OtherScriptFileReason

    public var id: String {
        name
    }

    public init(name: String, reason: OtherScriptFileReason) {
        self.name = name
        self.reason = reason
    }
}

/// Everything Settings › Commands shows, from one scan (D-163, D-164).
public struct CommandCatalogSnapshot: Sendable, Hashable {
    /// The bridge loaded with the v6 members; when `false` the pane shows only the D-163 warning.
    public var available: Bool
    /// The scripts folder from the bridge; `nil` without the bridge.
    public var folder: URL?
    /// The folder exists (the app never creates it, ADR 0042 open question 4).
    public var folderExists: Bool
    /// Command rows, sorted by slug.
    public var commands: [CommandListing]
    /// Entries that are not commands, sorted by name; hidden files are not listed.
    public var otherFiles: [OtherScriptFile]

    public init(
        available: Bool,
        folder: URL? = nil,
        folderExists: Bool = false,
        commands: [CommandListing] = [],
        otherFiles: [OtherScriptFile] = []
    ) {
        self.available = available
        self.folder = folder
        self.folderExists = folderExists
        self.commands = commands
        self.otherFiles = otherFiles
    }

    /// No bridge: what previews, tests and an old bundle see.
    public static let unavailable = CommandCatalogSnapshot(available: false)

    /// The row for `slug`, if the folder has that command.
    public func command(_ slug: String) -> CommandListing? {
        commands.first { $0.slug == slug }
    }

    /// The status of `slug`: the row's, or `missing`.
    public func status(of slug: String) -> CommandStatus {
        command(slug)?.status ?? .missing
    }

    /// Builds the snapshot from a folder listing: hidden entries dropped, the rest split into commands and other
    /// files (``CommandFileName/classify(name:kind:)``), each command joined with its approval.
    public static func make(
        folder: URL?,
        folderExists: Bool,
        files: [ScriptFile],
        approvals: [CommandApprovalRecord],
        approvalIsValid: (CommandApprovalRecord) -> Bool,
        runStates: [String: CommandRunState] = [:]
    ) -> CommandCatalogSnapshot {
        let bySlug = Dictionary(approvals.map { ($0.slug, $0) }, uniquingKeysWith: { _, last in last })
        var commands: [CommandListing] = []
        var others: [OtherScriptFile] = []
        for file in files {
            switch CommandFileName.classify(name: file.name, kind: file.kind) {
            case .hidden: continue
            case let .other(reason): others.append(OtherScriptFile(name: file.name, reason: reason))
            case .command:
                let approval = bySlug[file.name]
                commands.append(.make(
                    file: file,
                    approval: approval,
                    approvalIsValid: approval.map(approvalIsValid) ?? false,
                    runState: runStates[file.name] ?? .idle
                ))
            }
        }
        return CommandCatalogSnapshot(
            available: true,
            folder: folder,
            folderExists: folderExists,
            commands: commands.sorted { $0.slug < $1.slug },
            otherFiles: others.sorted { $0.name < $1.name }
        )
    }
}
