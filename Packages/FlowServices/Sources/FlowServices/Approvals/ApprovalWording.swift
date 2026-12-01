// ApprovalWording — the sentences a person who answers sees (D-148), shared by every channel so Slack, Discord, Teams
// and the Mac say the same thing.

import FlowEngine
import FlowStore
import Foundation

/// D-148's strings. Times are this Mac's local time ("3:42 PM"); vendor messages use whole-word durations
/// ("10 minutes", "2 hours", "1 day"), the Mac notification D-142's short words ("10 min", "1 h 30 min", "7 d").
/// Nothing here ever names a device id, run id, credential name or table name.
public struct ApprovalWording: Sendable {
    public var timeZone: TimeZone
    public var locale: Locale

    public init(timeZone: TimeZone = .current, locale: Locale = .current) {
        self.timeZone = timeZone
        self.locale = locale
    }

    /// "3:42 PM" in this Mac's zone.
    public func time(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = timeZone
        style.locale = locale
        return date.formatted(style)
    }

    /// Whole words, the largest unit that divides evenly first: "30 seconds", "10 minutes", "1 hour 30 minutes",
    /// "2 hours", "1 day".
    public static func vendorDuration(_ seconds: TimeInterval) -> String {
        parts(seconds).map { value, unit in
            let words = ["d": "day", "h": "hour", "min": "minute", "s": "second"][unit] ?? unit
            return "\(value) \(words)\(value == 1 ? "" : "s")"
        }.joined(separator: " ")
    }

    /// D-142's short words: "30 s", "10 min", "1 h 30 min", "7 d".
    public static func shortDuration(_ seconds: TimeInterval) -> String {
        parts(seconds).map { "\($0.0) \($0.1)" }.joined(separator: " ")
    }

    /// At most two units, largest first.
    private static func parts(_ seconds: TimeInterval) -> [(Int, String)] {
        var rest = max(0, Int(seconds.rounded()))
        var result: [(Int, String)] = []
        for (size, unit) in [(86400, "d"), (3600, "h"), (60, "min"), (1, "s")] where rest >= size {
            result.append((rest / size, unit))
            rest %= size
            if result.count == 2 {
                break
            }
        }
        return result.isEmpty ? [(0, "s")] : result
    }

    /// How a responder is named: the vendor's display name, else a mention of the id (`<@U0123>`), else "someone".
    public static func name(of responder: ApprovalDecision.Responder?) -> String {
        if let name = responder?.name, !name.isEmpty {
            return name
        }
        if let id = responder?.id, !id.isEmpty {
            return "<@\(id)>"
        }
        return "someone"
    }

    // MARK: - Vendor messages

    /// "Sereno · <Flow name> · answer within 10 minutes" (the open question's last line).
    public func openFooter(flowName: String, timeout: TimeInterval) -> String {
        "Sereno · \(flowName) · answer within \(Self.vendorDuration(timeout))"
    }

    /// The closed question's last line: "Approved by Ana at 3:42 PM", "Denied by Ana at 3:42 PM", "No answer in 10
    /// minutes · treated as denied", "Cancelled in Sereno".
    public func closedFooter(_ outcome: ApprovalMessageOutcome, timeout: TimeInterval) -> String {
        switch outcome {
        case let .approved(responder, at): "Approved by \(Self.name(of: responder)) at \(time(at))"
        case let .denied(responder, at): "Denied by \(Self.name(of: responder)) at \(time(at))"
        case let .timedOut(onTimeout):
            "No answer in \(Self.vendorDuration(timeout)) · treated as \(onTimeout.rawValue)"
        case .cancelled: "Cancelled in Sereno"
        }
    }

    /// The reply to a click on a question that is closed, or a token no question has (the same words, so a probe
    /// cannot tell an unknown token from a closed question that was never answered): "Already answered by Ana at
    /// 3:42 PM." when it was answered, else "This question is no longer open."
    public func alreadyAnswered(_ approval: PendingApproval?) -> ApprovalEphemeralReply {
        guard let approval, approval.state == .answered, let at = approval.decidedAt else {
            return ApprovalEphemeralReply(text: "This question is no longer open.")
        }
        return ApprovalEphemeralReply(text: "Already answered by \(Self.name(of: approval.decidedBy)) at \(time(at)).")
    }

    /// "Only <@U1> or <@U2> can answer this." (vendor mentions, so the vendor shows names); more than three: "Only the
    /// people on this question's list can answer it."
    public static func notAResponder(allowed: [String]) -> ApprovalEphemeralReply {
        guard !allowed.isEmpty, allowed.count <= 3 else {
            return ApprovalEphemeralReply(text: "Only the people on this question's list can answer it.")
        }
        let mentions = allowed.map { "<@\($0)>" }
        let list = switch mentions.count {
        case 1: mentions[0]
        case 2: "\(mentions[0]) or \(mentions[1])"
        default: "\(mentions[0]), \(mentions[1]) or \(mentions[2])"
        }
        return ApprovalEphemeralReply(text: "Only \(list) can answer this.")
    }

    // MARK: - This Mac's notification

    /// The notification's title: the rendered title, or the Flow name when there is none.
    public static func macTitle(_ question: ApprovalQuestion) -> String {
        if let title = question.title, !title.allSatisfy(\.isWhitespace) {
            return title
        }
        return question.flowName
    }

    /// The subtitle: the Flow name, left out when it is the title, then the home name when the question carries one
    /// (more than one home, ADR 0041 open question 6), joined with " · "; empty when neither.
    public static func macSubtitle(_ question: ApprovalQuestion) -> String {
        let flow = macTitle(question) == question.flowName ? nil : question.flowName
        return [flow, question.homeName].compactMap(\.self).joined(separator: " · ")
    }

    /// The body, then "Answer within 10 min. No answer counts as “Deny”." (the label the timeout takes; the time left,
    /// measured from `now`, when re-posted).
    public static func macBody(_ question: ApprovalQuestion, now: Date) -> String {
        let wait = question.isRepost ? question.expiresAt.timeIntervalSince(now) : question.timeout
        let label = question.onTimeout == .approved ? question.labels.approve : question.labels.deny
        let last = "Answer within \(shortDuration(max(wait, 0))). No answer counts as “\(label)”."
        guard let body = question.body, !body.allSatisfy(\.isWhitespace) else { return last }
        return body + "\n" + last
    }
}
