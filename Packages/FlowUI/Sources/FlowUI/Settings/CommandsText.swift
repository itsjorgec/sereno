// CommandsText — the words and formatting of Settings › Commands (D-163, D-164, D-165; ADR 0042 §7, §10). Pure
// functions over FlowEngine's command values, so every string is tested without a view.

import FlowEngine
import FlowServices
import Foundation

enum CommandsText {
    static let title = "Commands"
    static let intro = "A Run Command step runs a script you put in Sereno's scripts folder. Sereno can list and run "
        + "those scripts, never add or change them. Each script needs your approval before its first run and after "
        + "every change."
    static let guideButton = "How to write a script"
    static let bridgeMissing = "Run Command needs Sereno's macOS helper, which didn't load. Reinstall Sereno."
    static let folderMissingTooltip = "The folder doesn't exist yet. Step 2 below creates it."
    static let openFolder = "Open Scripts Folder"
    static let copyPath = "Copy Path"
    static let emptyHeading = "No scripts yet"
    static let stepOpen = "Open the scripts folder."
    static let stepCreate = "Create a script. Paste this into Terminal to make an example:"
    static let stepApprove = "Come back here and approve it with Touch ID."
    static let stepAdd = "Add a Run Command step to a Flow and pick the script."
    static let neverRuns = "Sereno never runs this for you: you paste it, so you see what it does."
    static let notExecutableDetail = "Run chmod +x on it in Terminal."
    static let cannotAuthenticate = "This Mac can't confirm with Touch ID or a password, so scripts can't be approved."
    static let fileChangedWhileReviewing = "The file changed while you were reviewing it. Review it again."
    static let noParameters = "No parameters."
    static let notApproved = "Not approved"
    static let noFlowUsesIt = "No Flow uses it"
    static let otherFiles = "Other files"
    static let approveFailed = "Could not approve the script."
    static let revokeFailed = "Could not revoke the approval."

    // MARK: - Paths and Terminal lines

    /// `path` with a leading `/Users/<name>` shown as `~` (D-163).
    static func shortened(_ path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0].isEmpty, parts[1] == "Users", !parts[2].isEmpty else { return path }
        return (["~"] + parts.dropFirst(3)).joined(separator: "/")
    }

    /// `text` in single quotes for zsh, an embedded `'` written as `'\''`.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The D-163 step 2 block that creates the example `hello` in `folder` and makes it executable.
    static func exampleSetup(folder: String) -> String {
        let quotedFolder = quoted(folder)
        let file = quoted(folder + "/hello")
        return [
            "mkdir -p \(quotedFolder) && cat > \(file) <<'SERENO'",
            "#!/bin/zsh",
            "# sereno: name = Hello",
            "# sereno: description = Prints the time as JSON",
            "# sereno: output = json",
            "exec /bin/date -u '+{\"utc\":\"%Y-%m-%dT%H:%M:%SZ\"}'",
            "SERENO",
            "chmod +x \(file)",
        ].joined(separator: "\n")
    }

    /// The D-164 "Not executable" copy: `chmod +x '<path>'`.
    static func chmodCommand(path: String) -> String {
        "chmod +x " + quoted(path)
    }

    // MARK: - Rows

    /// The status word a row shows: the run state wins over the status (D-164 "Running…", "Still running").
    static func statusWord(_ listing: CommandListing) -> String {
        switch listing.runState {
        case .running: "Running…"
        case .abandoned: "Still running"
        case .idle: listing.status.word
        }
    }

    /// The row's detail line under the status, if any (D-164).
    static func statusDetail(_ listing: CommandListing, now: Date) -> String? {
        if case let .abandoned(timedOutAt) = listing.runState {
            return stillRunning(since: timedOutAt, now: now)
        }
        switch listing.status {
        case .notExecutable: return notExecutableDetail
        case .invalid: return listing.status.detail
        default: return nil
        }
    }

    /// "Timed out 3 min ago. Sereno can't stop it; quit it in Activity Monitor if it's stuck."
    static func stillRunning(since timedOutAt: Date, now: Date) -> String {
        let minutes = max(1, Int(now.timeIntervalSince(timedOutAt) / 60))
        return "Timed out \(minutes) min ago. Sereno can't stop it; quit it in Activity Monitor if it's stuck."
    }

    /// The one trailing button of a row, by status (D-164); `nil` for statuses that have none.
    static func primaryAction(_ status: CommandStatus) -> CommandRowAction? {
        switch status {
        case .ready: .testRun
        case .needsApproval: .approve
        case .changedSinceApproval: .reviewChanges
        case .notExecutable, .invalid, .missing: nil
        }
    }

    static func revokedToast(_ name: String) -> String {
        "Approval revoked for “\(name)”"
    }

    static func approvedToast(_ name: String) -> String {
        "Approved “\(name)”"
    }

    // MARK: - Detail

    /// "Dec 5, 3:12 PM": the day and the time joined by a comma (ICU's own join reads "Dec 5 at 3:12 PM").
    static func shortDate(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        var base = Date.FormatStyle(locale: locale, timeZone: timeZone)
        base.calendar = Calendar(identifier: .gregorian)
        let day = date.formatted(base.month(.abbreviated).day())
        // ICU puts a narrow no-break space before AM/PM; the D-164 text uses a plain space.
        let time = date.formatted(base.hour().minute()).replacingOccurrences(of: "\u{202F}", with: " ")
        return day + ", " + time
    }

    /// "`ookla_speedtest` · 412 bytes · modified Dec 5, 3:12 PM" (the slug drawn monospace by the view).
    static func fileLine(
        _ file: ScriptFile, timeZone: TimeZone = .current, locale: Locale = .current
    ) -> String {
        var parts = [file.name, file.size == 1 ? "1 byte" : "\(file.size) bytes"]
        if let modified = file.modifiedAt {
            parts.append("modified " + shortDate(modified, timeZone: timeZone, locale: locale))
        }
        return parts.joined(separator: " · ")
    }

    static func output(_ mode: CommandOutputMode) -> String {
        switch mode {
        case .json: "JSON"
        case .text: "Text"
        case .none: "None"
        }
    }

    static func timeout(_ seconds: Int) -> String {
        "\(seconds) s"
    }

    /// "Approved Dec 5, 3:14 PM · SHA-256 3f2a9c4d1e0b…" or "Not approved" (D-164).
    static func approval(
        _ summary: CommandApprovalSummary?, timeZone: TimeZone = .current, locale: Locale = .current
    ) -> String {
        guard let summary else { return notApproved }
        let date = shortDate(summary.approvedAt, timeZone: timeZone, locale: locale)
        return "Approved \(date) · SHA-256 \(summary.sha256.prefix(12))…"
    }

    /// "SHA-256 3f2a9c4d…e81b" under the file in the approval sheet (D-165).
    static func sheetHash(_ sha256: String) -> String {
        guard sha256.count > 12 else { return "SHA-256 " + sha256 }
        return "SHA-256 \(sha256.prefix(8))…\(sha256.suffix(4))"
    }

    /// "2 Flows: ISP speed test, Night check" or "No Flow uses it" (the names drawn as links by the view).
    static func usedBy(_ names: [String]) -> String {
        switch names.count {
        case 0: noFlowUsesIt
        case 1: "1 Flow: " + names[0]
        default: "\(names.count) Flows: " + names.joined(separator: ", ")
        }
    }

    /// The Flows whose Run Command steps name `slug`, sorted by name.
    static func flows(using slug: String, in flows: [Flow]) -> [Flow] {
        flows.filter { flow in
            flow.actions.contains { $0.type == .runCommand && $0.config["command"] == .string(slug) }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Parameters table

    static func required(_ param: CommandParam) -> String {
        param.isRequired ? "Yes" : "No"
    }

    static func flag(_ param: CommandParam) -> String {
        param.flag?.headerText ?? "—"
    }

    /// The Rules cell: range, length, members, pattern and default, joined by "; " ("—" when none).
    static func rules(_ param: CommandParam) -> String {
        var parts: [String] = []
        switch param.type {
        case .integer, .number:
            if let range = range(param.min, param.max) {
                parts.append(range)
            }
        case .string:
            if let range = range(param.min, param.max) {
                parts.append(range + " characters")
            }
            if let pattern = param.pattern {
                parts.append("matches " + pattern)
            }
        case let .enumeration(members):
            parts.append("one of " + members.joined(separator: ", "))
        case .boolean:
            break
        }
        if let value = param.defaultValue {
            parts.append("default " + literal(value))
        }
        return parts.isEmpty ? "—" : parts.joined(separator: "; ")
    }

    static func typeName(_ type: CommandParamType) -> String {
        switch type {
        case .enumeration: "enum"
        default: type.headerText
        }
    }

    private static func range(_ low: Double?, _ high: Double?) -> String? {
        switch (low, high) {
        case let (low?, high?): "\(number(low))–\(number(high))"
        case let (low?, nil): "\(number(low)) or more"
        case let (nil, high?): "up to \(number(high))"
        case (nil, nil): nil
        }
    }

    static func number(_ value: Double) -> String {
        CommandArguments.decimalText(value)
    }

    private static func literal(_ value: JSONValue) -> String {
        switch value {
        case let .string(text): text
        case let .number(number): self.number(number)
        case let .bool(flag): flag ? "true" : "false"
        default: "—"
        }
    }

    // MARK: - Approval sheet

    static func approveTitle(_ name: String, isChange: Bool) -> String {
        isChange ? "Approve the new “\(name)”?" : "Approve “\(name)”?"
    }

    /// The D-165 message; the last sentence names at most two absolute paths the script execs.
    static func approveMessage(execPaths: [String]) -> String {
        let base = "Flows will be able to run this script whenever they ask. It runs as you, outside Sereno's "
            + "sandbox, and can do anything you can. Sereno checks this file before every run; if it changes, runs "
            + "stop until you approve it again. "
        let paths = Array(execPaths.prefix(2))
        switch paths.count {
        case 0: return base + "Programs it starts are not checked."
        case 1: return base + "Programs it starts, like \(paths[0]), are not checked."
        default: return base + "Programs it starts, like \(paths[0]) and \(paths[1]), are not checked."
        }
    }

    /// The owner-authentication reason, after "Sereno is trying to" (D-165).
    static func approveReason(slug: String) -> String {
        "approve the script “\(slug)” so Flows can run it"
    }

    // MARK: - Test run

    /// "Exit 0 · 31.2 s", "Failed · exit 2 · 0.4 s", "Exit status unknown · 31.2 s" (D-164); `nil` when the run was
    /// refused before the script started (the error message says why).
    static func testRunLine(_ result: CommandTestRunResult) -> String? {
        if case let .object(event)? = result.event {
            let duration = seconds(event["duration_ms"])
            guard case let .number(code)? = event["exit_code"] else {
                return ["Exit status unknown", duration].compactMap(\.self).joined(separator: " · ")
            }
            return ["Exit \(Int(code))", duration].compactMap(\.self).joined(separator: " · ")
        }
        guard let details = result.error?.details, let duration = seconds(details["duration_ms"]) else { return nil }
        if case let .number(code)? = details["exit_code"] {
            return "Failed · exit \(Int(code)) · \(duration)"
        }
        return "Failed · exit status unknown · \(duration)"
    }

    /// The stderr tail of a test run, from the event or the error details; `nil` when empty.
    static func testRunStderr(_ result: CommandTestRunResult) -> (text: String, truncated: Bool)? {
        let source: [String: JSONValue] = if case let .object(event)? = result.event {
            event
        } else {
            result.error?.details ?? [:]
        }
        guard case let .string(text)? = source["stderr"], !text.isEmpty else { return nil }
        return (text, source["stderr_truncated"] == .bool(true))
    }

    /// "Error output (3 lines)", with "(last 8 KB)" when truncated.
    static func stderrTitle(_ text: String, truncated: Bool) -> String {
        let trimmed = text.hasSuffix("\n") ? String(text.dropLast()) : text
        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false).count
        let count = lines == 1 ? "1 line" : "\(lines) lines"
        return "Error output (\(count))" + (truncated ? " (last 8 KB)" : "")
    }

    private static func seconds(_ value: JSONValue?) -> String? {
        guard case let .number(ms)? = value else { return nil }
        return String(format: "%.1f s", ms / 1000)
    }
}

/// The one trailing button of a script row (D-164).
enum CommandRowAction: Sendable, Hashable {
    case testRun
    case approve
    case reviewChanges

    var title: String {
        switch self {
        case .testRun: "Test run"
        case .approve: "Approve…"
        case .reviewChanges: "Review changes…"
        }
    }
}
