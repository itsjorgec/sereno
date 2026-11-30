// ApprovalRunText — the words a waiting or decided Approval step shows in the runs drawer and on the canvas
// (D-142 "Run view", D-145): time left, "Waiting for <channel>", the asked line, the decision summary, the canvas
// footer, the cancel confirm. Pure and UIKit-free so every sentence is tested on macOS.

import FlowEngine
import FlowServices
import Foundation

public enum ApprovalRunText {
    /// The waiting run's time left (D-145): at most two units, minutes the smallest, "less than 1 min left",
    /// "8 min left", "1 h 10 min left", "2 d 4 h left"; `nil` once the deadline has passed.
    public static func timeLeft(until expiresAt: Date, now: Date) -> String? {
        let seconds = expiresAt.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        let minutes = Int(seconds / 60)
        guard minutes > 0 else { return "less than 1 min left" }
        var rest = minutes
        var parts: [String] = []
        for (size, unit) in [(1440, "d"), (60, "h"), (1, "min")] where rest >= size {
            parts.append("\(rest / size) \(unit)")
            rest %= size
            if parts.count == 2 || rest == 0 {
                break
            }
        }
        return parts.joined(separator: " ") + " left"
    }

    /// After the deadline and before the runtime resolves the question (D-145).
    public static let timingOut = "Timing out\u{2026}"

    /// "8 min left", or "Timing out…" after the deadline: the Steps pane's duration column.
    public static func timeLeftText(until expiresAt: Date, now: Date) -> String {
        timeLeft(until: expiresAt, now: now) ?? timingOut
    }

    /// The run row's secondary line and the canvas footer while it waits: "Waiting for This Mac · 8 min left",
    /// "Waiting for Home alerts · Timing out…".
    public static func waitingLine(channel: String, expiresAt: Date, now: Date) -> String {
        "Waiting for \(channel) \u{00B7} " + timeLeftText(until: expiresAt, now: now)
    }

    /// The channel's name, or a neutral word when the channel was deleted while the question was open.
    public static func channelName(_ summary: ApprovalSummary?) -> String {
        summary?.channelName ?? "its channel"
    }

    /// The waiting step's Output tab (D-145): "No answer yet. Asked on This Mac at 3:34 PM; waits until 3:44 PM."
    /// A time on another day carries the date as the run list writes it.
    public static func askedLine(
        channel: String, requestedAt: Date, expiresAt: Date, now: Date, calendar: Calendar,
        locale: Locale = .current
    ) -> String {
        let asked = at(requestedAt, now: now, calendar: calendar, locale: locale)
        let until = at(expiresAt, now: now, calendar: calendar, locale: locale)
        return "No answer yet. Asked on \(channel) at \(asked); waits until \(until)."
    }

    /// A decided Approval step's summary line above its JSON (D-145), from the step's emitted event, its status and
    /// error (a cancelled step), the port it left on (a timeout) and the question's summary when it is known.
    /// `nil` for a step that is not an Approval or has nothing decided yet.
    public static func decisionLine(
        execution: ActionExecution, summary: ApprovalSummary?, now: Date, calendar: Calendar,
        locale: Locale = .current
    ) -> String? {
        guard execution.actionType == .approval, execution.status != .waiting, execution.status != .running else {
            return nil
        }
        if let code = cancellationCode(of: execution) {
            switch WaitingRunCancellation(rawValue: code) {
            case .flowDisabled: return "Cancelled: the Flow was turned off"
            case .flowDeleted: return "Cancelled: the Flow was deleted"
            case .cancelled, nil:
                let when = execution.finishedAt ?? summary?.decidedAt
                return "Cancelled in Sereno" + (when.map { " \u{00B7} " + at(
                    $0,
                    now: now,
                    calendar: calendar,
                    locale: locale
                ) } ?? "")
            }
        }
        guard let output = execution.output, let decision = output["decision"]?.stringValue else { return nil }
        let waited = output["waited_ms"]?.doubleValue.map { $0 / 1000 }
        switch ApprovalDecision.Outcome(rawValue: decision) {
        case .timedOut:
            let wait = summary.map { $0.expiresAt.timeIntervalSince($0.requestedAt) } ?? waited ?? 0
            let outcome = treatedAs(execution: execution, summary: summary)
            return "No answer in \(ApprovalWording.shortDuration(wait)) \u{00B7} treated as \(outcome.rawValue)"
        case .approved, .denied:
            let verb = decision == ApprovalDecision.Outcome.approved.rawValue ? "Approved" : "Denied"
            let time = decidedAt(output, summary).map { at($0, now: now, calendar: calendar, locale: locale) }
            let waitedPart = waited.map { "waited " + ApprovalWording.shortDuration($0) }
            let parts: [String?]
            if isMac(output) {
                parts = ["\(verb) on This Mac", time, waitedPart]
            } else {
                let channel = summary?.channelName ?? output["channel"]?.stringValue
                parts = ["\(verb) by \(responderName(output))", channel, time, waitedPart]
            }
            return parts.compactMap(\.self).joined(separator: " \u{00B7} ")
        case nil:
            return nil
        }
    }

    /// The second line under the decision: the answer's comment in quotes, when there is one (never in v1).
    public static func commentLine(_ execution: ActionExecution) -> String? {
        guard let comment = execution.output?["comment"]?.stringValue, !comment.isEmpty else { return nil }
        return "\u{201C}" + comment + "\u{201D}"
    }

    /// The node footer on the canvas (D-142 "Run view"): "Waiting for This Mac · 8 min left" while it waits;
    /// "Approved by Ana · 3:42 PM", "Approved on This Mac · 3:42 PM", "Denied by Ana · 3:42 PM",
    /// "No answer in 10 min · denied", "Cancelled" once decided. `nil` for anything else.
    public static func canvasFooter(
        execution: ActionExecution, summary: ApprovalSummary?, now: Date, calendar: Calendar,
        locale: Locale = .current
    ) -> String? {
        guard execution.actionType == .approval else { return nil }
        switch execution.status {
        case .waiting:
            guard let summary else { return "Waiting for an answer" }
            return waitingLine(channel: channelName(summary), expiresAt: summary.expiresAt, now: now)
        case .running, .failed:
            return nil
        case .cancelled:
            return cancellationCode(of: execution) == nil ? nil : "Cancelled"
        case .succeeded:
            guard let output = execution.output, let decision = output["decision"]?.stringValue else { return nil }
            let time = decidedAt(output, summary).map { at($0, now: now, calendar: calendar, locale: locale) }
            switch ApprovalDecision.Outcome(rawValue: decision) {
            case .timedOut:
                let waited = output["waited_ms"]?.doubleValue.map { $0 / 1000 } ?? 0
                let wait = summary.map { $0.expiresAt.timeIntervalSince($0.requestedAt) } ?? waited
                let outcome = treatedAs(execution: execution, summary: summary)
                return "No answer in \(ApprovalWording.shortDuration(wait)) \u{00B7} \(outcome.rawValue)"
            case .approved, .denied:
                let verb = decision == ApprovalDecision.Outcome.approved.rawValue ? "Approved" : "Denied"
                let who = isMac(output) ? "\(verb) on This Mac" : "\(verb) by \(responderName(output))"
                return [who, time].compactMap(\.self).joined(separator: " \u{00B7} ")
            case nil:
                return nil
            }
        }
    }

    /// The aborted row after a cancel (D-145): "Cancelled · waited 6 min".
    public static func cancelledRow(_ summary: ApprovalSummary) -> String? {
        guard summary.state == .cancelled, let decided = summary.decidedAt else { return nil }
        return "Cancelled \u{00B7} waited " + ApprovalWording
            .shortDuration(decided.timeIntervalSince(summary.requestedAt))
    }

    // MARK: - Cancel run… (D-145)

    public static let cancelTitle = "Cancel this run?"
    public static let keepWaiting = "Keep waiting"
    public static let cancelRun = "Cancel run"
    public static let cancelMenuTitle = "Cancel run\u{2026}"

    /// "The question in Home alerts is withdrawn and “Porch light guard” stops at “Was that you?”. Nothing after it
    /// runs."
    public static func cancelMessage(channel: String, flow: String, step: String) -> String {
        "The question in \(channel) is withdrawn and \u{201C}\(flow)\u{201D} stops at \u{201C}\(step)\u{201D}. "
            + "Nothing after it runs."
    }

    // MARK: - Helpers

    /// The error code of a step a cancel ended (`cancelled`, `flow_disabled`, `flow_deleted`), else `nil`.
    static func cancellationCode(of execution: ActionExecution) -> String? {
        guard execution.status == .cancelled else { return nil }
        let code = execution.error?.code ?? WaitingRunCancellation.cancelled.rawValue
        return WaitingRunCancellation(rawValue: code) == nil ? nil : code
    }

    private static func treatedAs(execution: ActionExecution, summary: ApprovalSummary?) -> ApprovalConfig.OnTimeout {
        if let port = execution.port, port == .approved || port == .denied {
            return port == .approved ? .approved : .denied
        }
        return summary?.onTimeout ?? .denied
    }

    private static func isMac(_ output: JSONValue) -> Bool {
        output["decided_by"]?["channel"]?.stringValue == ApprovalConfig.macChannel
    }

    /// The vendor's display name, else the user id, else "someone".
    private static func responderName(_ output: JSONValue) -> String {
        let responder = output["decided_by"]
        if let name = responder?["name"]?.stringValue, !name.isEmpty {
            return name
        }
        if let id = responder?["id"]?.stringValue, !id.isEmpty {
            return id
        }
        return "someone"
    }

    private static func decidedAt(_ output: JSONValue, _ summary: ApprovalSummary?) -> Date? {
        if let text = output["decided_at"]?.stringValue,
           let date = try? Date(text, strategy: Date.ISO8601FormatStyle())
        {
            return date
        }
        return summary?.decidedAt
    }

    /// "3:42 PM" today, "Yesterday 3:42 PM", "Nov 28, 3:42 PM" (the run list's words, D-21).
    static func at(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        RunRowText.startTime(date, now: now, calendar: calendar, locale: locale)
    }
}
