// ApprovalChannelsForms — the pure parts of Settings › Approval channels (D-146): kind words and glyphs, the status
// words, the editor draft (config keys per ADR 0040 §4), the slug a name gives, the Public URL check, the listener and
// Activity lines, and why "Check reachability" is disabled. No SwiftUI; the model and the pane use these.

import FlowEngine
import FlowServices
import FlowStore
import Foundation

// MARK: - Kinds

extension ApprovalChannelRecord.Kind {
    /// The word in the list's kind column (mockup 11: This Mac reads "Notifications").
    var word: String {
        switch self {
        case .mac: "Notifications"
        case .slack: "Slack"
        case .discord: "Discord"
        case .teams: "Teams"
        }
    }

    /// The SF Symbol drawn before the channel's name.
    var glyph: String {
        switch self {
        case .mac: "laptopcomputer"
        case .slack, .discord, .teams: "bubble.left"
        }
    }

    /// The kinds "Add channel" offers (decision D3: Teams is a normal kind, not "coming later").
    static let addable: [Self] = [.slack, .discord, .teams]

    var isRemote: Bool {
        self != .mac
    }
}

// MARK: - Status words

/// A channel's status in the list (D-146): the words and their tone.
struct ApprovalChannelStatus: Sendable, Hashable {
    enum Tone: Sendable, Hashable { case ready, off, warning }

    let text: String
    let tone: Tone
    /// "Open Notifications settings" follows the words (This Mac with notifications off).
    let opensNotificationSettings: Bool

    /// D-146's word for a missing config value; anything else reads "Needs a channel ID".
    static let configWords = [
        "public_key": "Needs a public key",
        "app_id": "Needs an app ID",
        "tenant_id": "Needs a tenant ID",
    ]

    init(_ readiness: ApprovalChannelReadiness) {
        switch readiness {
        case .ready: self.init("Ready", .ready)
        case .off: self.init("Off", .off)
        case let .needsCredential(field):
            self.init(field == "signing_secret" ? "Needs a signing secret" : "Needs a token", .warning)
        case let .needsConfig(field):
            self.init(Self.configWords[field] ?? "Needs a channel ID", .warning)
        case .needsPublicURL: self.init("Needs a public URL", .warning)
        case .needsTeamsInstall: self.init("Install the bot in a team to finish", .warning)
        case .notificationsOff:
            self.init("Notifications are off for Sereno", .warning, opensNotificationSettings: true)
        }
    }

    private init(_ text: String, _ tone: Tone, opensNotificationSettings: Bool = false) {
        self.text = text
        self.tone = tone
        self.opensNotificationSettings = opensNotificationSettings
    }

    /// "2 waiting" beside the status while questions are open; `nil` at zero.
    static func waiting(_ count: Int) -> String? {
        count > 0 ? "\(count) waiting" : nil
    }

    /// The tooltip on a refused switch-off or Delete (D-146).
    static func openQuestionsTooltip(_ count: Int) -> String {
        "Answer or cancel its \(count) open question\(count == 1 ? "" : "s") first."
    }
}

// MARK: - Editor draft

/// The editor's fields for one channel (D-146). `config` keys follow ADR 0040 §4; keys the editor does not show
/// (Teams' `conversation_id` and `service_url`) are kept as they were.
struct ApprovalChannelDraft: Sendable, Hashable {
    /// Credential presets (D-146) and their kinds.
    enum Preset {
        static let slackToken = "slack_approvals"
        static let slackSigning = "slack_approvals_signing"
        static let discordToken = "discord_approvals"
        static let teamsSecret = "teams_approvals"
    }

    static let publicKeyError = "A public key is 64 characters, 0–9 and a–f."

    var name: String
    /// `bot_token` (Slack, Discord) or `app_secret` (Teams): a credential name.
    var token: String
    /// Slack `signing_secret`: a credential name.
    var signingSecret: String
    var channelID: String
    var publicKey: String
    var appID: String
    var tenantID: String
    var responders: [String]

    init(_ record: ApprovalChannelRecord) {
        let config = record.config
        func string(_ key: String) -> String {
            config[key]?.stringValue ?? ""
        }
        name = record.name
        switch record.kind {
        case .slack: token = config["bot_token"]?.stringValue ?? Preset.slackToken
        case .discord: token = config["bot_token"]?.stringValue ?? Preset.discordToken
        case .teams: token = config["app_secret"]?.stringValue ?? Preset.teamsSecret
        case .mac: token = ""
        }
        signingSecret = config["signing_secret"]?.stringValue ?? Preset.slackSigning
        channelID = string("channel_id")
        publicKey = string("public_key")
        appID = string("app_id")
        tenantID = string("tenant_id")
        responders = config["responders"]?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    /// The credential kind and preset for the token popup's "New credential…".
    static func tokenCredential(for kind: ApprovalChannelRecord.Kind) -> GuideCredential? {
        switch kind {
        case .mac: nil
        case .slack: GuideCredential(name: Preset.slackToken, kind: .bearer)
        case .discord: GuideCredential(name: Preset.discordToken, kind: .custom)
        case .teams: GuideCredential(name: Preset.teamsSecret, kind: .custom)
        }
    }

    static let signingCredential = GuideCredential(name: Preset.slackSigning, kind: .custom)

    /// The public key's error, shown once something is typed.
    var publicKeyMessage: String? {
        let key = publicKey.trimmingCharacters(in: .whitespaces)
        return key.isEmpty || DiscordSignature.isValidPublicKey(key) ? nil : Self.publicKeyError
    }

    /// `record` with this draft's values; the name is trimmed (an empty one keeps the old name).
    func applied(to record: ApprovalChannelRecord) -> ApprovalChannelRecord {
        var result = record
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            result.name = trimmedName
        }
        var config = record.config.objectValue ?? [:]
        func set(_ key: String, _ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            config[key] = trimmed.isEmpty ? nil : .string(trimmed)
        }
        switch record.kind {
        case .mac:
            return result
        case .slack:
            set("bot_token", token)
            set("signing_secret", signingSecret)
            set("channel_id", channelID)
        case .discord:
            set("bot_token", token)
            set("public_key", publicKey.lowercased())
            set("channel_id", channelID)
        case .teams:
            set("app_id", appID)
            set("app_secret", token)
            set("tenant_id", tenantID)
        }
        config["responders"] = .array(responders.map(JSONValue.string))
        result.config = .object(config)
        return result
    }

    /// Splits pasted text into member ids (spaces, commas, new lines) and appends the new ones.
    mutating func addResponders(from text: String) {
        let ids = text.split { $0.isWhitespace || $0 == "," }.map(String.init)
        for id in ids where !responders.contains(id) {
            responders.append(id)
        }
    }
}

// MARK: - Slugs

enum ApprovalChannelSlug {
    /// "Home alerts" → `home-alerts`: lower case, runs of anything but letters and digits become one `-`, trimmed,
    /// at most 64 characters; `-2`, `-3`… when `taken` already holds it. Never `mac`.
    static func derive(from name: String, kind: ApprovalChannelRecord.Kind, taken: Set<String>) -> String {
        var slug = ""
        for scalar in name.lowercased().unicodeScalars {
            if ("a" ... "z").contains(scalar) || ("0" ... "9").contains(scalar) {
                slug.unicodeScalars.append(scalar)
            } else if !slug.isEmpty, !slug.hasSuffix("-") {
                slug += "-"
            }
        }
        while slug.hasSuffix("-") {
            slug.removeLast()
        }
        if slug.isEmpty {
            slug = kind.rawValue
        }
        slug = String(slug.prefix(ApprovalChannelRecord.maxSlugLength - 4))
        var blocked = taken
        blocked.insert(ApprovalChannelRecord.macChannelSlug)
        guard blocked.contains(slug) else { return slug }
        var index = 2
        while blocked.contains("\(slug)-\(index)") {
            index += 1
        }
        return "\(slug)-\(index)"
    }

    /// The channel slugs Approval steps in `flows` name (a slug in use is no longer derived from the name).
    static func used(in flows: [Flow]) -> Set<String> {
        var slugs: Set<String> = []
        for flow in flows {
            for action in flow.actions where action.type == .approval {
                let channel = action.config["channel"]?.stringValue ?? ApprovalConfig.macChannel
                slugs.insert(channel.isEmpty ? ApprovalConfig.macChannel : channel)
            }
        }
        return slugs
    }
}

// MARK: - Public URL

/// What the Public URL field does with the text the user committed (D-146).
enum PublicURLCheck: Sendable, Hashable {
    /// Blank: the stored URL is cleared.
    case clear
    /// Store `text` (as typed; the runtime normalises it). `droppedPath` shows "Saved as … The path is not needed."
    case save(text: String, droppedPath: Bool)
    /// Not stored; the `danger` line under the field.
    case refuse(String)

    static let httpMessage = "Use an https address."
    static let localMessage = "Use the tunnel's public name, not this Mac's own address."
    static let invalidMessage = "Enter the address your tunnel gives this Mac, like https://your-mac.your-tailnet.ts.net."

    static func evaluate(_ text: String) -> Self {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .clear }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") {
            return .refuse(httpMessage)
        }
        if lower.contains("://"), !lower.hasPrefix("https://") {
            return .refuse(invalidMessage)
        }
        let withScheme = lower.hasPrefix("https://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme), let host = components.host?.lowercased(),
              !host.isEmpty,
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":" })
        else { return .refuse(invalidMessage) }
        if isLocal(host) {
            return .refuse(localMessage)
        }
        let path = components.path
        let dropped = !(path.isEmpty || path == "/") || components.query != nil || components.fragment != nil
        return .save(text: trimmed, droppedPath: dropped)
    }

    /// `localhost`, a `.local` name, a loopback, link-local or private IPv4 address, or an IPv6 literal.
    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.contains(":") {
            return true
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (127, _), (10, _), (0, _), (192, 168), (169, 254): return true
        case let (172, second): return (16 ... 31).contains(second)
        default: return false
        }
    }

    /// "Saved as https://<host>. The path is not needed."
    static func droppedPathNote(stored: String) -> String {
        "Saved as \(stored). The path is not needed."
    }
}

// MARK: - Lines

enum ApprovalChannelsText {
    static let title = "Approval channels"
    static let intro = "An Approval asks a person before a Flow goes on. This Mac's notifications work now. Slack, "
        + "Discord and Teams need a public URL that reaches this Mac through a tunnel you run."
    static let macNote = "Questions appear as notifications with the Approve and Deny buttons. Answering needs this "
        + "Mac unlocked."
    static let publicURLHelp = "The address your tunnel gives this Mac. Only paths under /approvals/ need to reach it."
    static let forwardHelp = "Point your tunnel's /approvals/ path here."
    static let vendorURLMissing = "Set a public URL below first."
    static let publicURLPlaceholder = "https://your-mac.your-tailnet.ts.net"

    /// The listener line (D-146).
    static func listener(_ state: ApprovalServerState) -> String {
        switch state {
        case .off: "Off: no Slack, Discord or Teams channel is on"
        case let .listening(port): "Listening on 127.0.0.1:\(port)"
        case let .failed(reason): "Failed: \(reason)"
        }
    }

    /// The vendor's name for the URL row in a kind's editor.
    static func vendorURLLabel(_ kind: ApprovalChannelRecord.Kind) -> String? {
        switch kind {
        case .mac: nil
        case .slack: "Interactivity Request URL"
        case .discord: "Interactions Endpoint URL"
        case .teams: "Messaging endpoint"
        }
    }

    /// "This sends one request to <host> from your Mac."
    static func consent(host: String) -> String {
        "This sends one request to \(host) from your Mac."
    }

    /// The host of a stored `https://host[:port]`.
    static func host(of publicURL: String) -> String {
        URLComponents(string: publicURL)?.host ?? publicURL
    }

    /// Activity lines (D-146): counts only, never a name, id or token.
    static func activity(_ activity: ApprovalsActivity) -> [String] {
        let total = activity.pending + activity.answered24h + activity.timedOut24h + activity.refused24h
        guard total > 0 else { return ["No questions yet"] }
        var first = "\(activity.pending) waiting · \(activity.answered24h) answered"
        if activity.timedOut24h > 0 {
            first += " and \(activity.timedOut24h) timed out"
        }
        first += " in the last 24 h"
        var lines = [first]
        if activity.refused24h > 0 {
            let clicks = activity.refused24h == 1 ? "click" : "clicks"
            lines.append("\(activity.refused24h) \(clicks) refused from people not on the list (24 h)")
        }
        return lines
    }

    /// Why "Check reachability" is disabled (its tooltip), or `nil` when it can run.
    static func reachabilityBlocker(publicURL: String?, remoteChannelOn: Bool) -> String? {
        if publicURL == nil {
            return "Set a public URL first."
        }
        if !remoteChannelOn {
            return "Turn on a Slack, Discord or Teams channel first."
        }
        return nil
    }
}
