// TeamsCard — what a Teams approval channel sends and keeps (ADR 0040 §4(d), D-148): the Adaptive Card 1.5 of an open
// question (title, body, the last line, two `Action.Execute` buttons whose `data` holds the token and the decision, an
// `Action.Submit` in each `fallback`), the card of a closed question, the invoke responses, and the install the bot
// captured from Teams (`conversation_id`, `service_url`, the team's name for "Connected to …").

import FlowEngine
import FlowStore
import Foundation

/// The Adaptive Cards and invoke responses of the Teams channel.
public enum TeamsCard {
    /// The attachment content type of an Adaptive Card.
    public static let contentType = "application/vnd.microsoft.card.adaptive"
    /// The invoke response type that shows the clicker a message and leaves the card alone (Universal Actions).
    public static let messageType = "application/vnd.microsoft.activity.message"
    /// `Action.Execute` verbs.
    public static let approveVerb = "approve"
    public static let denyVerb = "deny"

    /// The open question's card.
    public static func open(_ question: ApprovalQuestion, wording: ApprovalWording) -> JSONValue {
        let footer = wording.openFooter(flowName: question.flowName, timeout: question.timeout)
        return card(
            title: question.title, body: question.body, footer: footer,
            actions: [
                button(question.labels.approve, verb: approveVerb, decision: .approved, token: question.token),
                button(question.labels.deny, verb: denyVerb, decision: .denied, token: question.token),
            ]
        )
    }

    /// The card once the question closed: the buttons go and the last line states the outcome (D-148).
    public static func closed(
        title: String?,
        body: String?,
        outcome: ApprovalMessageOutcome,
        timeout: TimeInterval,
        wording: ApprovalWording
    ) -> JSONValue {
        card(title: title, body: body, footer: wording.closedFooter(outcome, timeout: timeout), actions: [])
    }

    /// The closed card of an answered row (the invoke response to the click that answered it).
    public static func closed(_ row: PendingApproval, wording: ApprovalWording) -> JSONValue? {
        guard row.state == .answered, let by = row.decidedBy, let at = row.decidedAt else { return nil }
        let outcome: ApprovalMessageOutcome = row.decision == .approved ? .approved(by: by, at: at) :
            .denied(by: by, at: at)
        return closed(
            title: row.renderedTitle, body: row.renderedBody, outcome: outcome,
            timeout: row.expiresAt.timeIntervalSince(row.requestedAt), wording: wording
        )
    }

    /// The message activity that carries `card`.
    public static func activity(_ card: JSONValue, id: String? = nil) -> JSONValue {
        var activity: [String: JSONValue] = [
            "type": "message",
            "attachments": [["contentType": .string(contentType), "content": card]],
        ]
        if let id {
            activity["id"] = .string(id)
        }
        return .object(activity)
    }

    /// The `adaptiveCard/action` invoke response that replaces the card with `card`.
    public static func invokeResponse(card: JSONValue) -> JSONValue {
        ["statusCode": 200, "type": .string(contentType), "value": card]
    }

    /// The `adaptiveCard/action` invoke response that shows `text` to the clicker only and leaves the card as it is.
    public static func invokeResponse(message text: String) -> JSONValue {
        ["statusCode": 200, "type": .string(messageType), "value": .string(text)]
    }

    /// "Only … can answer this." for Teams: Teams cannot mention a bare object id in a card, so the sentence names
    /// nobody (D-148's wording for a list it cannot show).
    public static let notAResponder = "Only the people on this question's list can answer it."

    private static func card(title: String?, body: String?, footer: String, actions: [JSONValue]) -> JSONValue {
        var blocks: [JSONValue] = []
        if let title, !title.allSatisfy(\.isWhitespace) {
            blocks.append([
                "type": "TextBlock",
                "text": .string(unlinked(title)),
                "weight": "Bolder",
                "size": "Medium",
                "wrap": true,
            ])
        }
        if let body, !body.allSatisfy(\.isWhitespace) {
            blocks.append(["type": "TextBlock", "text": .string(unlinked(body)), "wrap": true])
        }
        blocks.append([
            "type": "TextBlock",
            "text": .string(footer),
            "size": "Small",
            "isSubtle": true,
            "wrap": true,
        ])
        var card: [String: JSONValue] = [
            "type": "AdaptiveCard",
            "$schema": "http://adaptivecards.io/schemas/adaptive-card.json",
            "version": "1.5",
            "body": .array(blocks),
        ]
        if !actions.isEmpty {
            card["actions"] = .array(actions)
        }
        return .object(card)
    }

    /// Rendered text with every `](` broken by a zero-width space, so a `[text](url)` markdown link shows as typed
    /// and can never hide the address it opens (Adaptive Card markdown has no reliable escape).
    static func unlinked(_ text: String) -> String {
        text.replacingOccurrences(of: "](", with: "]\u{200B}(")
    }

    private static func button(
        _ title: String,
        verb: String,
        decision: ApprovalDecision.Outcome,
        token: String
    ) -> JSONValue {
        let data: JSONValue = ["token": .string(token), "decision": .string(decision.rawValue)]
        return [
            "type": "Action.Execute",
            "title": .string(title),
            "verb": .string(verb),
            "data": data,
            "style": decision == .approved ? "positive" : "destructive",
            "fallback": ["type": "Action.Submit", "title": .string(title), "data": data],
        ]
    }
}

/// Where the bot posts: what Teams told it when it was installed (ADR 0040 §4(d) "captured when the bot is installed
/// in the team"). Kept in the channel's `config`; none of it is a secret.
public struct TeamsInstall: Sendable, Hashable {
    /// Config keys.
    public static let conversationIDKey = "conversation_id"
    public static let serviceURLKey = "service_url"
    public static let conversationNameKey = "conversation_name"
    /// The tenant the bot was installed from. Separate from `tenant_id` (the single-tenant bot's token authority) so
    /// pinning the install never changes where a multi-tenant bot asks for its token.
    public static let installTenantIDKey = "install_tenant_id"

    public var conversationID: String
    public var serviceURL: String
    /// The team's (or chat's) name, for "Connected to <name>"; `nil` when Teams did not say.
    public var conversationName: String?
    public var tenantID: String?

    public init(conversationID: String, serviceURL: String, conversationName: String? = nil, tenantID: String? = nil) {
        self.conversationID = conversationID
        self.serviceURL = serviceURL
        self.conversationName = conversationName
        self.tenantID = tenantID
    }

    /// The hosts a Bot Framework `serviceUrl` lives under; the bot's access token is sent to no other.
    public static let allowedServiceHostSuffixes = [".botframework.com", ".trafficmanager.net", ".teams.microsoft.com"]

    /// Whether `text` is an https Bot Framework service address (no user info, no port), where the bot's access
    /// token may go. A captured, restored or stored address outside these hosts is refused.
    public static func isAllowedServiceURL(_ text: String) -> Bool {
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.user == nil,
              url.password == nil, url.port == nil, let host = url.host()?.lowercased()
        else { return false }
        return allowedServiceHostSuffixes.contains { host.hasSuffix($0) && host.count > $0.count }
    }

    /// The install stored in `config`, or `nil` before the bot was installed.
    public init?(config: JSONValue) {
        guard let id = config[Self.conversationIDKey]?.stringValue, !id.allSatisfy(\.isWhitespace),
              let url = config[Self.serviceURLKey]?.stringValue, !url.allSatisfy(\.isWhitespace)
        else { return nil }
        conversationID = id
        serviceURL = url
        conversationName = config[Self.conversationNameKey]?.stringValue
        tenantID = config[Self.installTenantIDKey]?.stringValue
    }

    /// "Connected to Home" for the channel's editor (D-146), or `nil` before the bot was installed.
    public static func connectionSentence(config: JSONValue) -> String? {
        guard let install = TeamsInstall(config: config) else { return nil }
        let name = install.conversationName.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
        return "Connected to \(name ?? "a Teams conversation")"
    }

    /// `config` with this install written in.
    public func applied(to config: JSONValue) -> JSONValue {
        var members = config.objectValue ?? [:]
        members[Self.conversationIDKey] = .string(conversationID)
        members[Self.serviceURLKey] = .string(serviceURL)
        if let conversationName, !conversationName.isEmpty {
            members[Self.conversationNameKey] = .string(conversationName)
        }
        if let tenantID, !tenantID.isEmpty {
            members[Self.installTenantIDKey] = .string(tenantID)
        }
        return .object(members)
    }
}
