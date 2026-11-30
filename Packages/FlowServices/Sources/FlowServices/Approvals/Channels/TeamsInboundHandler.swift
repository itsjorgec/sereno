// TeamsInboundHandler — `POST /approvals/teams` (ADR 0040 §4(d), §5, §8). Every activity must carry a Bot Framework JWT
// (`Authorization: Bearer …`) signed by a key from the Bot Framework's key set, for the App ID of an enabled Teams
// channel, inside its validity with 5 minutes of skew, whose `serviceUrl` claim equals the activity's; anything else is
// `401` and nothing is acted on. Then: an `adaptiveCard/action` invoke (a click on Approve or Deny) is answered through
// the coordinator and replied to in the same response with the refreshed card, or a message to the clicker only; an
// `Action.Submit` fallback click (a `message` whose `value` holds the token) is answered the same way with an empty
// `200`; every other activity from an allowed tenant records where the bot was installed (install capture) and gets an
// empty `200`.

import FlowEngine
import FlowStore
import Foundation

/// Saves a channel whose config the handler changed (install capture). The App wires it to
/// `AppRuntime.saveApprovalChannel(_:)`.
public typealias TeamsInstallRecorder = @Sendable (ApprovalChannelRecord) async -> Void

public struct TeamsInboundHandler: ApprovalInboundHandler {
    public let kind: ApprovalChannelRecord.Kind = .teams
    private let keys: TeamsSigningKeys
    private let recordInstall: TeamsInstallRecorder?

    public init(
        transport: any HTTPTransport,
        clock: any SchedulerClock,
        configurationURL: URL = TeamsSigningKeys.openIDConfigurationURL,
        recordInstall: TeamsInstallRecorder? = nil
    ) {
        keys = TeamsSigningKeys(transport: transport, clock: clock, configurationURL: configurationURL)
        self.recordInstall = recordInstall
    }

    public init(keys: TeamsSigningKeys, recordInstall: TeamsInstallRecorder? = nil) {
        self.keys = keys
        self.recordInstall = recordInstall
    }

    public func handle(_ request: ApprovalInboundRequest, context: ApprovalInboundContext) async
        -> ApprovalInboundResponse
    {
        let activity: TeamsActivity
        let channels: [ApprovalChannelRecord]
        switch await verify(request, context: context) {
        case let .verified(verifiedActivity, verifiedChannels):
            activity = verifiedActivity
            channels = verifiedChannels
        case let .refused(response): return response
        }
        if activity.type == "invoke", activity.name == "adaptiveCard/action" {
            return await answerInvoke(activity, channels: channels, context: context)
        }
        if activity.type == "message", activity.value?["token"]?.stringValue != nil {
            return await answerSubmit(activity, channels: channels, context: context)
        }
        await capture(activity, channels: channels)
        return .ok
    }

    // MARK: - Verification

    /// The JWT and the activity, in ADR 0040 §4(d)'s order; on success the enabled channels the activity is for.
    enum Verification {
        case verified(TeamsActivity, [ApprovalChannelRecord])
        case refused(ApprovalInboundResponse)
    }

    func verify(_ request: ApprovalInboundRequest, context: ApprovalInboundContext) async -> Verification {
        guard let token = TeamsJWT.bearer(request.header("authorization")),
              case let .success(jwt) = TeamsJWT.parse(token), let kid = jwt.keyID,
              case let .success(key) = await keys.key(id: kid),
              let secKey = key.secKey(), jwt.verifySignature(with: secKey)
        else { return .refused(.unauthorized) }
        guard let body = try? JSONDecoder().decode(JSONValue.self, from: request.body), body.objectValue != nil else {
            return .refused(.badRequest)
        }
        let activity = TeamsActivity(body)
        let appIDs = Set(context.channels.compactMap(\.teamsAppID))
        guard case let .success(audience) = jwt.checkClaims(
            audiences: appIDs, serviceURL: activity.serviceURL, now: context.now
        ), key.isEndorsed(for: activity.channelID) else { return .refused(.unauthorized) }
        let channels = context.channels.filter { $0.teamsAppID == audience && $0.allowsTenant(activity.tenantID) }
        guard !channels.isEmpty else { return .refused(ApprovalInboundResponse(status: 403)) }
        return .verified(activity, channels)
    }

    // MARK: - Answers

    private func answerInvoke(
        _ activity: TeamsActivity,
        channels: [ApprovalChannelRecord],
        context: ApprovalInboundContext
    ) async -> ApprovalInboundResponse {
        guard let click = activity.click else { return .badRequest }
        let result = await answer(click, activity: activity, channels: channels, context: context)
        let reply: JSONValue = switch result {
        case let .accepted(row):
            TeamsCard.closed(row, wording: context.wording).map { TeamsCard.invokeResponse(card: $0) } ??
                TeamsCard.invokeResponse(message: context.wording.alreadyAnswered(row).text)
        case let .closed(row):
            TeamsCard.invokeResponse(message: context.wording.alreadyAnswered(row).text)
        case .refused:
            TeamsCard.invokeResponse(message: TeamsCard.notAResponder)
        }
        return ApprovalInboundResponse(status: 200, json: reply)
    }

    /// An `Action.Submit` fallback click: answered, but a `message` activity has no reply to the clicker.
    private func answerSubmit(
        _ activity: TeamsActivity,
        channels: [ApprovalChannelRecord],
        context: ApprovalInboundContext
    ) async -> ApprovalInboundResponse {
        guard let click = activity.click else { return .badRequest }
        _ = await answer(click, activity: activity, channels: channels, context: context)
        return .ok
    }

    /// Hands the click to the coordinator for the channel the question belongs to: the channel installed in this
    /// conversation first; a channel that does not own the token answers `.closed(nil)` without side effects, so the
    /// next is tried.
    private func answer(
        _ click: TeamsActivity.Click,
        activity: TeamsActivity,
        channels: [ApprovalChannelRecord],
        context: ApprovalInboundContext
    ) async -> ApprovalAnswerResult {
        let conversation = activity.baseConversationID
        let ordered = channels.filter { TeamsInstall(config: $0.config)?.conversationID == conversation } +
            channels.filter { TeamsInstall(config: $0.config)?.conversationID != conversation }
        var result = ApprovalAnswerResult.closed(nil)
        for channel in ordered {
            result = await context.answer(ApprovalAnswer(
                token: click.token, decision: click.decision, responder: activity.responder, channelID: channel.id
            ))
            if case .closed(nil) = result {
                continue
            }
            break
        }
        return result
    }

    // MARK: - Install capture

    /// Records where the bot can post. The bot added to a team or chat (`conversationUpdate` with the bot among
    /// `membersAdded`, or `installationUpdate` `add`) connects the channel there: the channel already in this
    /// conversation, else the one not installed yet, else the only one, and that move only when the person who added
    /// the bot is on the channel's responder list (anyone else in the tenant could otherwise send the questions where
    /// no responder sees them, and a timeout that approves would let them through). Any other activity only refreshes
    /// a changed `service_url` (or connects a channel that has no install yet). An activity that names no tenant
    /// connects nothing, so every install pins its tenant.
    private func capture(_ activity: TeamsActivity, channels: [ApprovalChannelRecord]) async {
        guard let recordInstall, let conversation = activity.baseConversationID,
              let tenant = activity.tenantID, !tenant.allSatisfy(\.isWhitespace),
              let serviceURL = activity.serviceURL, URL(string: serviceURL)?.scheme?.lowercased() == "https"
        else { return }
        let install = TeamsInstall(
            conversationID: conversation, serviceURL: serviceURL, conversationName: activity.conversationName,
            tenantID: activity.tenantID
        )
        let here = channels.first { TeamsInstall(config: $0.config)?.conversationID == conversation }
        let notInstalled = channels.first { TeamsInstall(config: $0.config) == nil }
        let target: ApprovalChannelRecord? = if let here {
            here
        } else if let notInstalled {
            notInstalled
        } else if activity.addsBot, channels.count == 1, channels[0].isTeamsResponder(activity.responder.id) {
            channels[0]
        } else {
            nil
        }
        guard var record = target else { return }
        let config = install.applied(to: record.config)
        guard config != record.config else { return }
        record.config = config
        await recordInstall(record)
    }
}

/// The parts of a Bot Framework activity the handler reads.
struct TeamsActivity {
    struct Click {
        var token: String
        var decision: ApprovalDecision.Outcome
    }

    var json: JSONValue

    init(_ json: JSONValue) {
        self.json = json
    }

    var type: String? {
        json["type"]?.stringValue
    }

    var name: String? {
        json["name"]?.stringValue
    }

    var value: JSONValue? {
        json["value"]
    }

    var serviceURL: String? {
        json["serviceUrl"]?.stringValue
    }

    var channelID: String? {
        json["channelId"]?.stringValue
    }

    var tenantID: String? {
        json["channelData"]?["tenant"]?["id"]?.stringValue ?? json["conversation"]?["tenantId"]?.stringValue
    }

    /// The conversation without a thread's `;messageid=…` suffix: a click on a card posted to a channel arrives in
    /// the reply thread of that post.
    var baseConversationID: String? {
        guard let id = json["conversation"]?["id"]?.stringValue, !id.isEmpty else { return nil }
        return id.components(separatedBy: ";messageid=").first ?? id
    }

    /// The team's name, else the conversation's, else the channel's.
    var conversationName: String? {
        let candidates = [
            json["channelData"]?["team"]?["name"]?.stringValue,
            json["conversation"]?["name"]?.stringValue,
            json["channelData"]?["channel"]?["name"]?.stringValue,
        ]
        return candidates.compactMap(\.self).first { !$0.allSatisfy(\.isWhitespace) }
    }

    /// Whether this activity says the bot was just added (to a team, a channel or a chat).
    var addsBot: Bool {
        if type == "installationUpdate" {
            return json["action"]?.stringValue == "add"
        }
        guard type == "conversationUpdate", let bot = json["recipient"]?["id"]?.stringValue else { return false }
        return (json["membersAdded"]?.arrayValue ?? []).contains { $0["id"]?.stringValue == bot }
    }

    /// Who clicked: the Entra object id (what D-146's "Who can answer" holds), else the Teams user id; the display
    /// name Teams sends.
    var responder: ApprovalDecision.Responder {
        let from = json["from"]
        let objectID = from?["aadObjectId"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        return ApprovalDecision.Responder(
            channel: ApprovalChannelRecord.Kind.teams.rawValue,
            id: objectID ?? from?["id"]?.stringValue,
            name: from?["name"]?.stringValue
        )
    }

    /// The button's `data`: `value.action.data` on an `Action.Execute` invoke, `value` on an `Action.Submit` message.
    var click: Click? {
        let data = (type == "invoke" ? value?["action"]?["data"] : value) ?? .null
        guard let token = data["token"]?.stringValue,
              let decision = data["decision"]?.stringValue.flatMap(ApprovalDecision.Outcome.init(rawValue:)),
              decision != .timedOut
        else { return nil }
        return Click(token: token, decision: decision)
    }
}

extension ApprovalChannelRecord {
    /// The Teams channel's App ID, trimmed; `nil` when blank or not a Teams channel.
    var teamsAppID: String? {
        guard kind == .teams, let id = config["app_id"]?.stringValue?.trimmingCharacters(in: .whitespaces),
              !id.isEmpty else { return nil }
        return id
    }

    /// Whether `id` is on the channel's own responder list (`config.responders`).
    func isTeamsResponder(_ id: String?) -> Bool {
        guard let id, !id.isEmpty else { return false }
        return (config["responders"]?.arrayValue ?? []).contains { $0.stringValue == id }
    }

    /// Whether an activity from `tenant` may act on this channel: the single-tenant bot's `tenant_id` when set, else
    /// the tenant the bot was first installed from, else any (the first install pins it).
    func allowsTenant(_ tenant: String?) -> Bool {
        let configured = [config["tenant_id"]?.stringValue, config[TeamsInstall.installTenantIDKey]?.stringValue]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        guard let configured else { return true }
        return tenant?.caseInsensitiveCompare(configured) == .orderedSame
    }
}
