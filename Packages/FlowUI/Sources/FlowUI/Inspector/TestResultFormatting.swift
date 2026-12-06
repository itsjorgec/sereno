// TestResultFormatting — the TEST RESULT section's text (DESIGN §8 "Test result", D-20) and the Test sheet's
// "which input" sentence (#24). UIKit-free.

import FlowEngine
import FlowServices
import Foundation

/// What the TEST RESULT section shows for one ``ActionTestResult``.
public struct TestResultPresentation: Sendable, Hashable {
    /// The action produced an output.
    public var succeeded: Bool
    /// "Succeeded · 212 ms" or "Failed · http_status".
    public var headline: String
    /// The output, or the error event `{ "error": { code, message, action } }` (PRD §7).
    public var payload: JSONValue
    /// Which input the test used, so a synthetic "Run now" event is never mistaken for a real one.
    public var inputNote: String?
    /// An Approval's question as the channel would show it (D-143 "Preview · not sent"); nothing was sent.
    public var approvalPreview: ApprovalPreview?
    /// A Run Command's stderr tail and its disclosure title (D-167 "Error output").
    public var errorOutput: RunCommandRunText.ErrorOutput?

    /// `type` is the tested action's: an Approval's result is a preview (D-143).
    public init(_ result: ActionTestResult, type: ActionType? = nil, command: String? = nil) {
        self.init(
            output: result.output, error: result.error, durationMilliseconds: result.durationMilliseconds, type: type,
            command: command
        )
        inputNote = switch result.inputSource {
        case .provided: "Input: provided"
        case .lastRun: "Input: last real run"
        case .lastRunSynthetic: "Input: Run now event (synthetic)"
        case .liveSample: "Input: live sample (no run recorded)"
        case .declaredShape: "Input: declared shape (no run recorded)"
        }
    }

    /// From the parts of an ``ActionTestResult`` (its memberwise init is internal to FlowServices).
    /// `command` is a Run Command's slug: its result leads with the D-167 summary line.
    public init(
        output: JSONValue?, error: RunError?, durationMilliseconds: Double, type: ActionType? = nil,
        command: String? = nil
    ) {
        if type == .runCommand {
            let slug = command ?? output?.objectValue?["command"]?.stringValue ?? ""
            let summary = RunCommandRunText.summary(slug: slug, output: output, error: error)
            errorOutput = RunCommandRunText.errorOutput(output: output, error: error)
            if let output, error == nil {
                succeeded = true
                headline = summary ?? "Succeeded · " + Self.duration(durationMilliseconds)
                payload = output
            } else {
                let error = error ?? RunError(code: "unknown", message: "The test produced no output.")
                succeeded = false
                headline = summary ?? "Failed · " + error.code
                payload = error.event
            }
        } else if type == .approval, error == nil, let output, let preview = ApprovalPreview(output) {
            succeeded = true
            headline = ApprovalForm.previewHeadline + (preview.channel.map { " \u{00B7} " + $0 } ?? "")
            approvalPreview = preview
            // The emitted shape the run would carry downstream, without the preview's own fields.
            if case var .object(members) = output {
                members["preview"] = nil
                payload = .object(members)
            } else {
                payload = output
            }
        } else if let output, error == nil {
            succeeded = true
            headline = "Succeeded · " + Self.duration(durationMilliseconds)
            payload = output
        } else {
            let error = error ?? RunError(code: "unknown", message: "The test produced no output.")
            succeeded = false
            headline = "Failed · " + error.code
            payload = error.event
        }
    }

    /// `212 ms`; under 1 ms reads `<1 ms`; 10 s and more read in seconds with one decimal (`12.4 s`).
    public static func duration(_ milliseconds: Double) -> String {
        if milliseconds < 1 {
            return "<1 ms"
        }
        if milliseconds >= 10000 {
            return String(format: "%.1f s", milliseconds / 1000)
        }
        return "\(Int(milliseconds.rounded())) ms"
    }
}

/// The question an Approval's test rendered (`preview` in the result, FlowServices `ApprovalPreviewExecutor`).
public struct ApprovalPreview: Sendable, Hashable {
    public var title: String?
    public var body: String?
    public var approve: String
    public var deny: String
    /// The channel's name ("This Mac", "Home alerts").
    public var channel: String?
    /// "Sereno · Porch light guard · answer within 10 minutes".
    public var footer: String

    public init?(_ output: JSONValue) {
        guard let preview = output["preview"], preview.objectValue != nil else { return nil }
        title = preview["title"]?.stringValue
        body = preview["body"]?.stringValue
        approve = preview["labels"]?["approve"]?.stringValue ?? "Approve"
        deny = preview["labels"]?["deny"]?.stringValue ?? "Deny"
        channel = preview["channel"]?.stringValue
        footer = preview["footer"]?.stringValue
            ?? "Sereno \u{00B7} " + (preview["flow_name"]?.stringValue ?? "")
    }
}

/// The run whose recorded data the inspector shows as samples, as the Test sheet names it.
public struct SampleRunInfo: Sendable, Hashable {
    public var runID: RunID
    public var startedAt: Date
    /// The trigger's display name, `nil` when the run has no trigger execution (Send to Flow, re-run).
    public var triggerName: String?
    /// The run came from "Run now": its trigger event was the declared shape, not a real event.
    public var isSynthetic: Bool

    public init(runID: RunID, startedAt: Date, triggerName: String?, isSynthetic: Bool = false) {
        self.runID = runID
        self.startedAt = startedAt
        self.triggerName = triggerName
        self.isSynthetic = isSynthetic
    }
}

/// The Test sheet's sentence (#24).
public enum TestInputDescription {
    /// "Uses the input of run 18:51 · Motion" or "No run yet — uses a live sample of the trigger".
    public static func text(for run: SampleRunInfo?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let run else { return "No run yet \u{2014} uses a live sample of the trigger" }
        var text = "Uses the input of run " + time(run.startedAt, now: now, calendar: calendar)
        if run.isSynthetic {
            return text + " (synthetic Run now event)"
        }
        if let trigger = run.triggerName, !trigger.isEmpty {
            text += " · " + trigger
        }
        return text
    }

    /// The time alone today, else the day and time.
    static func time(_ date: Date, now: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = calendar.timeZone
        if !calendar.isDate(date, inSameDayAs: now) {
            style = Date.FormatStyle(date: .abbreviated, time: .shortened)
            style.timeZone = calendar.timeZone
        }
        return date.formatted(style)
    }
}

/// An `Equatable` stand-in for `AppModel.lastTestResult` (a tuple), for `onChange`.
struct TestResultKey: Hashable {
    var slug: Slug
    var result: ActionTestResult
}
