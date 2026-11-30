// DiscordInboundHandler — `POST /approvals/discord`, Discord's Interactions Endpoint (ADR 0040 §4(c), §5, §8).
// The Ed25519 signature over `X-Signature-Timestamp + raw body` is checked against each enabled Discord channel's
// public key before anything is parsed (`401` otherwise, as Discord requires). Then `type: 1` (PING) → `{ "type": 1 }`;
// `type: 3` (a button click) → the answer goes to the coordinator and the reply travels in this response: callback
// type 7 replaces the message (final line, no buttons) when accepted, callback type 4 with flag 64 (only the clicker
// sees it) when refused or closed. Nothing here logs a header, a body, a token or a user id.

import FlowEngine
import FlowStore
import Foundation

public struct DiscordInboundHandler: ApprovalInboundHandler {
    public let kind = ApprovalChannelRecord.Kind.discord

    public init() {}

    public func handle(
        _ request: ApprovalInboundRequest,
        context: ApprovalInboundContext
    ) async -> ApprovalInboundResponse {
        let signature = request.header("X-Signature-Ed25519")
        let timestamp = request.header("X-Signature-Timestamp")
        let verified = context.channels.filter { channel in
            guard let key = channel.config["public_key"]?.stringValue else { return false }
            let result = DiscordSignature.verify(
                signature: signature, timestamp: timestamp, body: request.body, publicKey: key, now: context.now
            )
            if case .success = result {
                return true
            }
            return false
        }
        guard !verified.isEmpty else { return .unauthorized }
        guard let payload = try? JSONDecoder().decode(JSONValue.self, from: request.body),
              let type = payload["type"]?.intValue
        else { return .badRequest }
        switch type {
        case 1:
            return ApprovalInboundResponse(status: 200, json: ["type": 1])
        case 3:
            return await click(payload, verified: verified, context: context)
        default:
            return .badRequest
        }
    }

    private func click(
        _ payload: JSONValue, verified: [ApprovalChannelRecord], context: ApprovalInboundContext
    ) async -> ApprovalInboundResponse {
        guard let customID = payload["data"]?["custom_id"]?.stringValue,
              let (decision, token) = Self.parse(customID: customID),
              let user = payload["member"]?["user"] ?? payload["user"],
              let userID = user["id"]?.stringValue, !userID.isEmpty
        else { return .badRequest }
        // Several channels may share one Discord application (one public key): the one whose channel the click came
        // from is asked first, then the others; a channel that does not own the token answers `.closed(nil)` and
        // changes nothing, so the next is tried (as Slack and Teams do).
        let interactionChannel = payload["channel_id"]?.stringValue ?? payload["channel"]?["id"]?.stringValue
        let ordered = verified.filter { Self.channelID($0) == interactionChannel } +
            verified.filter { Self.channelID($0) != interactionChannel }
        let name = [user["global_name"]?.stringValue, user["username"]?.stringValue]
            .compactMap(\.self).first { !$0.isEmpty }
        let responder = ApprovalDecision.Responder(channel: kind.rawValue, id: userID, name: name)
        var result = ApprovalAnswerResult.closed(nil)
        for channel in ordered {
            result = await context.answer(ApprovalAnswer(
                token: token, decision: decision, responder: responder, channelID: channel.id,
                updatesMessageInResponse: true
            ))
            if case .closed(nil) = result {
                continue
            }
            break
        }
        switch result {
        case let .accepted(row):
            let at = row.decidedAt ?? context.now
            let decider = row.decidedBy ?? responder
            let outcome: ApprovalMessageOutcome = (row.decision ?? decision) == .approved
                ? .approved(by: decider, at: at) : .denied(by: decider, at: at)
            let data = DiscordMessage.closed(
                title: row.renderedTitle, body: row.renderedBody, outcome: outcome,
                timeout: row.expiresAt.timeIntervalSince(row.requestedAt), wording: context.wording
            )
            return ApprovalInboundResponse(status: 200, json: ["type": 7, "data": data])
        case let .closed(row):
            return Self.ephemeral(context.wording.alreadyAnswered(row))
        case let .refused(allowed):
            return Self.ephemeral(ApprovalWording.notAResponder(allowed: allowed))
        }
    }

    /// The channel's `channel_id`, trimmed.
    static func channelID(_ channel: ApprovalChannelRecord) -> String? {
        channel.config["channel_id"]?.stringValue?.trimmingCharacters(in: .whitespaces)
    }

    /// `approve:<token>` → (`approved`, token); `deny:<token>` → (`denied`, token); anything else `nil`.
    static func parse(customID: String) -> (ApprovalDecision.Outcome, String)? {
        if customID.hasPrefix(DiscordMessage.approvePrefix) {
            return (.approved, String(customID.dropFirst(DiscordMessage.approvePrefix.count)))
        }
        if customID.hasPrefix(DiscordMessage.denyPrefix) {
            return (.denied, String(customID.dropFirst(DiscordMessage.denyPrefix.count)))
        }
        return nil
    }

    /// Callback type 4 (`CHANNEL_MESSAGE_WITH_SOURCE`) with flag 64: only the clicker sees it; the message stays.
    static func ephemeral(_ reply: ApprovalEphemeralReply) -> ApprovalInboundResponse {
        ApprovalInboundResponse(status: 200, json: [
            "type": 4,
            "data": [
                "content": .string(reply.text),
                "flags": .number(Double(DiscordMessage.ephemeralFlag)),
                "allowed_mentions": DiscordMessage.noMentions,
            ],
        ])
    }
}
