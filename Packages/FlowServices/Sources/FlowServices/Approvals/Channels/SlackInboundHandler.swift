// SlackInboundHandler — `POST /approvals/slack` (ADR 0040 §4(b), §5, §8): checks `X-Slack-Signature` over the raw body
// with each enabled Slack channel's signing secret (300 s window) before anything is parsed, then answers `200` with
// an empty body at once (Slack's 3 s rule) and resolves the click after the response is sent. A refused clicker or a
// closed question gets a reply only they see, through the click's `response_url`. Nothing here logs; the listener
// logs path, status and milliseconds.

import FlowEngine
import FlowStore
import Foundation

/// The Slack Interactivity route of the approvals listener.
public struct SlackInboundHandler: ApprovalInboundHandler {
    /// The buttons' `action_id`s (``SlackBlocks/buttons(labels:token:)``).
    static let approveAction = "approve"
    static let denyAction = "deny"

    public var kind: ApprovalChannelRecord.Kind {
        .slack
    }

    public init() {}

    public func handle(
        _ request: ApprovalInboundRequest,
        context: ApprovalInboundContext
    ) async -> ApprovalInboundResponse {
        let verified = await Self.verifiedChannels(request, context: context)
        guard !verified.isEmpty else { return .unauthorized }
        switch Self.parse(request.body) {
        case let .challenge(challenge):
            return ApprovalInboundResponse(status: 200, json: ["challenge": .string(challenge)])
        case .ignored:
            return .ok
        case .malformed:
            return .badRequest
        case let .click(click):
            // One Slack app (one signing secret) may serve several channels: the channel the click came from is asked
            // first, then the others; a channel that does not own the token answers `.closed(nil)` and changes nothing.
            let ordered = verified.filter { Self.channelID($0) == click.channelID } +
                verified.filter { Self.channelID($0) != click.channelID }
            let replyRef = click.responseURL.map(JSONValue.string)
            return ApprovalInboundResponse(status: 200) {
                let result = await Self.answer(click, channels: ordered, replyRef: replyRef, context: context)
                let reply: ApprovalEphemeralReply? = switch result {
                case .accepted: nil
                case let .closed(row): context.wording.alreadyAnswered(row)
                case let .refused(allowed): ApprovalWording.notAResponder(allowed: allowed)
                }
                if let reply, let replyRef {
                    await context.reply(reply, replyRef)
                }
            }
        }
    }

    /// Hands the click to the coordinator for each channel in turn until one owns the token.
    static func answer(
        _ click: Click, channels: [ApprovalChannelRecord], replyRef: JSONValue?, context: ApprovalInboundContext
    ) async -> ApprovalAnswerResult {
        var result = ApprovalAnswerResult.closed(nil)
        for channel in channels {
            result = await context.answer(ApprovalAnswer(
                token: click.token,
                decision: click.decision,
                responder: ApprovalDecision.Responder(channel: "slack", id: click.userID, name: click.userName),
                channelID: channel.id,
                replyRef: replyRef
            ))
            if case .closed(nil) = result {
                continue
            }
            break
        }
        return result
    }

    static func channelID(_ channel: ApprovalChannelRecord) -> String? {
        channel.config["channel_id"]?.stringValue?.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Signature

    /// The enabled Slack channels whose signing secret verifies the request, in order; empty means `401`.
    static func verifiedChannels(
        _ request: ApprovalInboundRequest, context: ApprovalInboundContext
    ) async -> [ApprovalChannelRecord] {
        let signature = request.header("X-Slack-Signature")
        let timestamp = request.header("X-Slack-Request-Timestamp")
        guard signature != nil, timestamp != nil else { return [] }
        var verified: [ApprovalChannelRecord] = []
        for channel in context.channels where channel.kind == .slack && channel.enabled {
            let name = channel.config["signing_secret"]?.stringValue
                ?? SlackApprovalChannel.defaultSigningSecretCredential
            guard let secret = try? await context.secrets.secret(named: name), !secret.isEmpty else { continue }
            switch SlackSignature.verify(
                signature: signature, timestamp: timestamp, body: request.body, secret: secret, now: context.now
            ) {
            case .success: verified.append(channel)
            case .failure(.missingHeader), .failure(.malformedTimestamp), .failure(.stale),
                 .failure(.malformedSignature):
                // Independent of the secret: no other channel can verify it either.
                return []
            case .failure(.mismatch): continue
            }
        }
        return verified
    }

    // MARK: - Payload

    /// A verified button click.
    struct Click: Sendable, Hashable {
        var token: String
        var decision: ApprovalDecision.Outcome
        var userID: String
        var userName: String?
        var responseURL: String?
        /// The Slack channel the message is in (`channel.id`, else `container.channel_id`).
        var channelID: String?
    }

    enum Parsed: Sendable, Hashable {
        case click(Click)
        /// An Events API `url_verification` body (not used by Sereno; answered so the console accepts the URL).
        case challenge(String)
        /// A well-formed payload that is not one of Sereno's button clicks (`view_submission`, another action…).
        case ignored
        case malformed
    }

    /// Reads a signed body: a `url_verification` JSON object, or `payload=<JSON>` form-encoded.
    static func parse(_ body: Data) -> Parsed {
        if body.first == UInt8(ascii: "{") {
            guard let json = try? JSONDecoder().decode(JSONValue.self, from: body), json.objectValue != nil
            else { return .malformed }
            if json["type"]?.stringValue == "url_verification", let challenge = json["challenge"]?.stringValue {
                return .challenge(challenge)
            }
            return .ignored
        }
        guard let text = String(data: body, encoding: .utf8), let fields = FormURLEncoded.decode(text),
              let payload = fields.first(where: { $0.name == "payload" })?.value,
              let json = try? JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8)), json.objectValue != nil
        else { return .malformed }
        guard json["type"]?.stringValue == "block_actions" else { return .ignored }
        guard let action = json["actions"]?[0], let token = action["value"]?.stringValue,
              let userID = json["user"]?["id"]?.stringValue, !userID.isEmpty
        else { return .ignored }
        let decision: ApprovalDecision.Outcome
        switch action["action_id"]?.stringValue {
        case approveAction: decision = .approved
        case denyAction: decision = .denied
        default: return .ignored
        }
        let name = [json["user"]?["name"]?.stringValue, json["user"]?["username"]?.stringValue]
            .compactMap(\.self).first { !$0.isEmpty }
        return .click(Click(
            token: token, decision: decision, userID: userID, userName: name,
            responseURL: json["response_url"]?.stringValue,
            channelID: json["channel"]?["id"]?.stringValue ?? json["container"]?["channel_id"]?.stringValue
        ))
    }
}

/// `application/x-www-form-urlencoded`, as browsers and Slack write it: `&`-separated `name=value` pairs, `+` for a
/// space, `%XX` for a byte.
enum FormURLEncoded {
    /// The pairs in order, or `nil` when a name or value has a bad percent escape or is not UTF-8.
    static func decode(_ text: String) -> [(name: String, value: String)]? {
        var result: [(name: String, value: String)] = []
        for pair in text.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = unescape(parts[0]), let value = unescape(parts.count > 1 ? parts[1] : "") else {
                return nil
            }
            result.append((name, value))
        }
        return result
    }

    private static func unescape(_ text: Substring) -> String? {
        text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }
}
