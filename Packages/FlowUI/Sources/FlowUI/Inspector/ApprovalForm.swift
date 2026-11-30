// ApprovalForm — the words and per-Mac checks of the Approval inspector (D-143): the channel popup's choices, the
// channel's warning line, the This Mac line, Who can answer's help and id shapes, the credential and length lines,
// the engine's Approval findings in product words, and the "runs this Flow and waits" top line. Channels are per
// Mac, so what depends on them is checked here rather than by the engine (ADR 0040 §2: "shows as a
// TriggerIssue-style warning in the inspector"). UIKit-free and SwiftUI-free.

import FlowEngine
import FlowServices
import FlowStore
import Foundation

/// One entry of the Channel popup.
public struct ApprovalChannelChoice: Sendable, Hashable, Identifiable {
    public var slug: String
    public var name: String
    public var kind: ApprovalChannelRecord.Kind
    public var isEnabled: Bool
    /// The channel's own Who can answer list.
    public var responders: [String]

    public var id: String {
        slug
    }

    /// The popup's secondary words: "Notifications" for This Mac, the kind ("Slack"), "Slack · off" when off.
    public var secondary: String {
        let word = ApprovalForm.kindWord(kind)
        return isEnabled ? word : word + " \u{00B7} off"
    }

    init(_ record: ApprovalChannelRecord) {
        slug = record.slug
        name = record.name
        kind = record.kind
        isEnabled = record.enabled
        responders = record.config["responders"]?.arrayValue?.compactMap(\.stringValue)
            .filter { !$0.allSatisfy(\.isWhitespace) } ?? []
    }

    public init(slug: String, name: String, kind: ApprovalChannelRecord.Kind, isEnabled: Bool, responders: [String]) {
        self.slug = slug
        self.name = name
        self.kind = kind
        self.isEnabled = isEnabled
        self.responders = responders
    }
}

/// A Flow that runs this one with Send to Flow and waits for it (ADR 0040 §3 `approval_in_waited_flow`).
public struct WaitingCaller: Sendable, Hashable {
    public var flowID: FlowID
    public var name: String
    /// The caller's wait, its Send to Flow `timeout_seconds` (30 s by default).
    public var seconds: Double
}

public enum ApprovalForm {
    // MARK: - Strings (D-143)

    public static let denyHelp = "Takes the denied path. The step records \u{201C}timed out\u{201D}."
    public static let approveWarning = "Silence lets it through: no answer takes the approved path."
    public static let macResponders = "Anyone at this Mac while it is unlocked."
    public static let setUpChannels = "Set up channels\u{2026}"
    public static let setItUp = "Set it up \u{203A}"
    public static let channelOff = "This channel is off. Questions fail until you turn it on in Settings \u{203A} "
        + "Approval channels."
    public static let titleOrBody = "Write a title or a body."
    public static let credential = "A credential can\u{2019}t go in a question."
    public static let tooLong = "Longer than 2,000 characters: the end is cut off."
    public static let waitRange = "Choose a wait between 30 seconds and 7 days."
    public static let buttonLength = "Keep each button to 24 characters."
    public static let noResponders = "Name at least one person who can answer, here or in the channel\u{2019}s "
        + "settings."
    public static let onlyThese = "Only these people. The channel\u{2019}s list is not used."
    public static let testTooltip = "Shows the question. Never sends it."
    public static let timeoutHelp = "For posting the question. The wait is set above."
    public static let previewHeadline = "Preview \u{00B7} not sent"

    /// "Notifications", "Slack", "Discord", "Teams".
    public static func kindWord(_ kind: ApprovalChannelRecord.Kind) -> String {
        switch kind {
        case .mac: "Notifications"
        case .slack: "Slack"
        case .discord: "Discord"
        case .teams: "Teams"
        }
    }

    // MARK: - Channel

    /// The popup's entries (D-143): This Mac first, then the channels that are on by name, then those that are off.
    /// Without a list yet, This Mac alone.
    public static func choices(_ records: [ApprovalChannelRecord]?) -> [ApprovalChannelChoice] {
        let all = (records ?? []).map(ApprovalChannelChoice.init)
        let mac = all.first { $0.slug == ApprovalConfig.macChannel } ?? ApprovalChannelChoice(
            slug: ApprovalConfig.macChannel, name: ApprovalChannelNames.macName, kind: .mac, isEnabled: true,
            responders: []
        )
        let others = all.filter { $0.slug != ApprovalConfig.macChannel }
        let byName: (ApprovalChannelChoice, ApprovalChannelChoice) -> Bool = {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return [mac] + others.filter(\.isEnabled).sorted(by: byName) + others.filter { !$0.isEnabled }
            .sorted(by: byName)
    }

    /// The config's channel slug; `mac` when absent or blank.
    public static func channelSlug(_ config: [String: JSONValue]) -> String {
        let raw = config["channel"]?.stringValue ?? ""
        return raw.allSatisfy(\.isWhitespace) ? ApprovalConfig.macChannel : raw
    }

    /// The line under Channel (D-143).
    public enum ChannelLine: Sendable, Hashable {
        /// The channel is off: `warning`.
        case off
        /// The channel is on but not ready: its D-146 status as a `warning` line with "Set it up ›".
        case notReady(String)
        /// No channel on this Mac has the slug: `warning`.
        case unknown(slug: String)

        public var text: String {
            switch self {
            case .off: ApprovalForm.channelOff
            case let .notReady(text): text
            case let .unknown(slug):
                "No channel \u{201C}\(slug)\u{201D} on this Mac. Choose one, or add it in Settings \u{203A} Approval "
                    + "channels."
            }
        }

        /// "Set it up ›" follows the line.
        public var offersSetUp: Bool {
            if case .notReady = self {
                return true
            }
            return false
        }
    }

    /// The line under Channel for `slug`, or `nil`. `loaded` says the channel list has been read (no slug is called
    /// unknown before); `readiness` is the chosen channel's, when known.
    public static func channelLine(
        slug: String, choices: [ApprovalChannelChoice], loaded: Bool, readiness: ApprovalChannelReadiness?
    ) -> ChannelLine? {
        guard let choice = choices.first(where: { $0.slug == slug }) else {
            return loaded ? .unknown(slug: slug) : nil
        }
        guard choice.isEnabled else { return .off }
        guard let readiness, let words = readinessWords(readiness) else { return nil }
        return .notReady("\(choice.name) \(words).")
    }

    /// D-146's status words as the rest of a sentence about the channel ("needs a public URL"); `nil` when ready or
    /// off (the off line says it).
    public static func readinessWords(_ readiness: ApprovalChannelReadiness) -> String? {
        switch readiness {
        case .ready, .off: nil
        case let .needsCredential(field):
            field == "signing_secret" ? "needs a signing secret" : "needs a token"
        case let .needsConfig(field):
            switch field {
            case "public_key": "needs a public key"
            case "app_id": "needs an app ID"
            case "tenant_id": "needs a tenant ID"
            default: "needs a channel ID"
            }
        case .needsPublicURL: "needs a public URL"
        case .needsTeamsInstall: "needs the bot installed in a team"
        case .notificationsOff: "can\u{2019}t ask: notifications are off for Sereno"
        }
    }

    // MARK: - Who can answer

    /// The chip field's placeholder for the channel's kind.
    public static func responderPlaceholder(_ kind: ApprovalChannelRecord.Kind) -> String {
        switch kind {
        case .discord: "Discord user ID, like 80351110224678912"
        case .teams: "Teams user ID"
        case .mac, .slack: "Slack member ID, like U0123ABCD"
        }
    }

    /// The help under Who can answer: "Empty: the channel's list answers (2 people)." or "Only these people. …".
    public static func respondersHelp(own: [String], channel: [String]) -> String? {
        guard own.isEmpty else { return onlyThese }
        guard !channel.isEmpty else { return nil }
        let people = channel.count == 1 ? "1 person" : "\(channel.count) people"
        return "Empty: the channel\u{2019}s list answers (\(people))."
    }

    /// The `warning` for ids of the wrong shape, `nil` when every id fits the kind.
    public static func responderShapeWarning(_ ids: [String], kind: ApprovalChannelRecord.Kind) -> String? {
        switch kind {
        case .slack:
            let bad = ids.contains { id in !(id.hasPrefix("U") || id.hasPrefix("W")) }
            return bad ? "Slack member IDs start with U or W." : nil
        case .discord:
            let bad = ids.contains { id in !((17 ... 20).contains(id.count) && id.allSatisfy(\.isASCIIDigit)) }
            return bad ? "A Discord user ID is 17 to 20 digits." : nil
        case .mac, .teams:
            return nil
        }
    }

    /// The `responders` list of a config, blanks dropped.
    public static func responders(_ config: [String: JSONValue]) -> [String] {
        config["responders"]?.arrayValue?.compactMap(\.stringValue).filter { !$0.allSatisfy(\.isWhitespace) } ?? []
    }

    // MARK: - Text checks

    /// Whether `text` names a credential (`$credential:x`, or `credentials.x` inside `{{ }}`), the rule
    /// `FlowValidationContext`'s scanner and the executor's `credential_misuse` follow.
    public static func namesCredential(_ text: String) -> Bool {
        if text.contains("$credential:") {
            return true
        }
        guard Template.containsExpression(text), let range = text.range(of: "credentials.") else { return false }
        guard range.lowerBound > text.startIndex else { return true }
        let before = text[text.index(before: range.lowerBound)]
        return !(before.isLetter || before.isNumber || before == "_" || before == "." || before == "-")
    }

    /// Whether the written text is longer than the question keeps (2,000 characters).
    public static func isTooLong(_ text: String) -> Bool {
        text.count > ApprovalConfig.textLimit
    }

    /// The engine's Approval findings in D-143's words; `nil` for any other finding.
    public static func engineMessage(path: String, message: String) -> String? {
        if path == "title", message.contains("title or a body") {
            return titleOrBody
        }
        if path == "timeout", message.contains("between 30s and 7d") {
            return waitRange
        }
        if path.hasPrefix("labels."), message.contains("at most \(ApprovalConfig.labelLimit) characters") {
            return buttonLength
        }
        return nil
    }

    // MARK: - approval_in_waited_flow (ADR 0040 §3)

    /// The Flows among `flows` that run `flow` with Send to Flow and wait for it, by name.
    public static func waitingCallers(of flow: Flow, among flows: [Flow]) -> [WaitingCaller] {
        var callers: [WaitingCaller] = []
        for other in flows where other.id != flow.id {
            let waits = other.actions.filter { action in
                action.type == .sendToFlow && action.enabled
                    && action.config["target_flow"]?.stringValue == flow.slug.rawValue
                    && (action.config["mode"]?.stringValue ?? SendToFlowConfig.Mode.wait.rawValue)
                    == SendToFlowConfig.Mode.wait.rawValue
            }
            guard let first = waits.first else { continue }
            let seconds = first.config["timeout_seconds"]?.doubleValue ?? defaultCallerTimeout
            callers.append(WaitingCaller(flowID: other.id, name: other.name, seconds: seconds))
        }
        return callers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A Send to Flow `wait` gives up after 30 s unless its `timeout_seconds` says otherwise.
    static let defaultCallerTimeout: Double = 30

    /// The top line (D-143): "“Bedtime” runs this Flow and waits 30 s for it. While this question is open, that
    /// wait fails." / "“Bedtime” and 2 other Flows run this Flow and wait for it. While this question is open,
    /// those waits fail."; `nil` with no callers.
    public static func waitedFlowLine(_ callers: [WaitingCaller]) -> String? {
        guard let first = callers.first else { return nil }
        if callers.count == 1 {
            return "\u{201C}\(first.name)\u{201D} runs this Flow and waits \(ApprovalWaitWords.short(first.seconds)) "
                + "for it. While this question is open, that wait fails."
        }
        let others = callers.count - 1
        let more = others == 1 ? "1 other Flow" : "\(others) other Flows"
        return "\u{201C}\(first.name)\u{201D} and \(more) run this Flow and wait for it. While this question is open, "
            + "those waits fail."
    }

    /// "Open “Bedtime” ›".
    public static func openCaller(_ caller: WaitingCaller) -> String {
        "Open \u{201C}\(caller.name)\u{201D} \u{203A}"
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}
