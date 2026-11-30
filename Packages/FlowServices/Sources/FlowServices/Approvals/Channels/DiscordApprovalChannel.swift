// DiscordApprovalChannel — the `discord` approval channel (ADR 0040 §4(c), D-146, D-148): posts the question to a
// Discord channel with the bot token (`POST /channels/{id}/messages`, one action row of two buttons whose `custom_id`
// carries the one-time token) and, once the question timed out or was cancelled, edits the message
// (`PATCH /channels/{id}/messages/{id}`): buttons removed, the last line stating the outcome. An answer replaces the
// message in the interaction response itself (callback type 7, `DiscordInboundHandler`), so the coordinator does not
// update it a second time.

import FlowEngine
import FlowStore
import Foundation

/// The Discord message text and payloads, pure and shared by the channel and the inbound handler.
enum DiscordMessage {
    /// Discord's REST base (API v10).
    static let apiBase = "https://discord.com/api/v10"
    /// Discord's `content` limit.
    static let maxContent = 2000
    /// The credential the bot token is read from when the channel's `config.bot_token` names none (D-146 preset).
    static let defaultBotTokenCredential = "discord_approvals"
    /// `approve:<token>` / `deny:<token>` (ADR 0040 §4(c)).
    static let approvePrefix = "approve:"
    static let denyPrefix = "deny:"
    /// Button styles: success (green), danger (red).
    static let successStyle = 3
    static let dangerStyle = 4
    /// Interaction callback flag for an only-to-the-clicker message.
    static let ephemeralFlag = 64

    /// The message text: the title in bold, the body, then the small last line (`-# `, Discord's subtext). Over
    /// 2,000 characters the body (then the title) is cut with "…" so the last line always stays.
    static func content(title: String?, body: String?, footer: String) -> String {
        let last = "-# " + footer
        var title = title.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : unlinked($0) }
        var body = body.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : unlinked($0) }
        func assembled() -> String {
            ([title.map { "**\($0)**" }, body, last].compactMap(\.self)).joined(separator: "\n")
        }
        var text = assembled()
        if text.count > maxContent, let current = body {
            let excess = text.count - maxContent
            body = current.count > excess + 1 ? String(current.prefix(current.count - excess - 1)) + "…" : nil
            text = assembled()
        }
        if text.count > maxContent, let current = title {
            let excess = text.count - maxContent
            title = current.count > excess + 1 ? String(current.prefix(current.count - excess - 1)) + "…" : nil
            text = assembled()
        }
        return String(text.prefix(maxContent))
    }

    /// Rendered text with `\`, `[` and `]` escaped, so a `[text](url)` masked link shows as typed and can never hide
    /// the address it opens (a bare URL still shows itself).
    static func unlinked(_ text: String) -> String {
        var result = ""
        for character in text {
            if character == "\\" || character == "[" || character == "]" {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }

    /// No rendered text may ping anyone (`@everyone`, roles, users): the user's template output is data.
    static let noMentions: JSONValue = ["parse": []]

    /// The open question: content, and one action row with the two buttons.
    static func post(_ question: ApprovalQuestion, wording: ApprovalWording) -> JSONValue {
        [
            "content": .string(content(
                title: question.title, body: question.body,
                footer: wording.openFooter(flowName: question.flowName, timeout: question.timeout)
            )),
            "allowed_mentions": noMentions,
            "components": [[
                "type": 1,
                "components": [
                    button(
                        label: question.labels.approve,
                        customID: approvePrefix + question.token,
                        style: successStyle
                    ),
                    button(label: question.labels.deny, customID: denyPrefix + question.token, style: dangerStyle),
                ],
            ]],
        ]
    }

    static func button(label: String, customID: String, style: Int) -> JSONValue {
        [
            "type": 2,
            "style": .number(Double(style)),
            "label": .string(String(label.prefix(80))),
            "custom_id": .string(customID),
        ]
    }

    /// The closed question: the same title and body, the outcome as the last line, no buttons.
    static func closed(
        title: String?, body: String?, outcome: ApprovalMessageOutcome, timeout: TimeInterval, wording: ApprovalWording
    ) -> JSONValue {
        [
            "content": .string(content(
                title: title, body: body, footer: wording.closedFooter(outcome, timeout: timeout)
            )),
            "allowed_mentions": noMentions,
            "components": [],
        ]
    }

    /// Whether `text` is a Discord snowflake (digits only), so it can go into a URL path as is.
    static func isSnowflake(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 20 && text.utf8.allSatisfy { (0x30 ... 0x39).contains($0) }
    }
}

/// Posts and edits approval questions in a Discord channel through the bot (ADR 0040 §4(c)). The bot token is read
/// through the `SecretStore` at each call and kept for that call only; it never reaches a log, an error or a result.
public struct DiscordApprovalChannel: ApprovalChannel {
    public let kind = ApprovalChannelRecord.Kind.discord
    private let transport: any HTTPTransport
    private let secrets: any SecretStore
    private let wording: ApprovalWording

    public init(transport: any HTTPTransport, secrets: any SecretStore, wording: ApprovalWording = ApprovalWording()) {
        self.transport = transport
        self.secrets = secrets
        self.wording = wording
    }

    init(_ dependencies: ApprovalChannelDependencies) {
        self.init(transport: dependencies.transport, secrets: dependencies.secrets)
    }

    public func post(_ question: ApprovalQuestion) async throws -> JSONValue {
        let channelID = try Self.channelID(question.channel)
        let response = try await send(
            "POST", path: "/channels/\(channelID)/messages",
            json: DiscordMessage.post(question, wording: wording), channel: question.channel
        )
        guard let reply = try? JSONDecoder().decode(JSONValue.self, from: response.body),
              let messageID = reply["id"]?.stringValue, DiscordMessage.isSnowflake(messageID)
        else { throw ApprovalChannelError("Discord did not return the message.") }
        return ["channel_id": .string(channelID), "message_id": .string(messageID)]
    }

    public func update(_ message: ApprovalMessage, outcome: ApprovalMessageOutcome) async throws {
        guard let channelID = message.messageRef?["channel_id"]?.stringValue,
              let messageID = message.messageRef?["message_id"]?.stringValue,
              DiscordMessage.isSnowflake(channelID), DiscordMessage.isSnowflake(messageID)
        else { throw ApprovalChannelError("The Discord message is not known.") }
        let body = DiscordMessage.closed(
            title: message.title, body: message.body, outcome: outcome,
            timeout: message.expiresAt.timeIntervalSince(message.requestedAt), wording: wording
        )
        _ = try await send(
            "PATCH", path: "/channels/\(channelID)/messages/\(messageID)", json: body, channel: message.channel
        )
    }

    static func channelID(_ channel: ApprovalChannelRecord) throws -> String {
        let id = (channel.config["channel_id"]?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
        guard DiscordMessage.isSnowflake(id) else {
            throw ApprovalChannelError("The Discord channel ID is missing or not a Discord ID.")
        }
        return id
    }

    private func send(
        _ method: String, path: String, json: JSONValue, channel: ApprovalChannelRecord
    ) async throws -> HTTPTransportResponse {
        let credential = channel.config["bot_token"]?.stringValue ?? DiscordMessage.defaultBotTokenCredential
        guard let token = try? await secrets.secret(named: credential), !token.isEmpty else {
            throw ApprovalChannelError("The Discord bot token is not in Credentials.")
        }
        guard let url = URL(string: DiscordMessage.apiBase + path) else {
            throw ApprovalChannelError("The Discord address could not be built.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("DiscordBot (sereno, 1)", forHTTPHeaderField: "User-Agent")
        request.httpBody = HTTPResponseWriter.encode(json)
        let response: HTTPTransportResponse
        do {
            response = try await transport.perform(
                request,
                options: HTTPTransportOptions(timeout: 10, followRedirects: false, maxResponseBytes: 1024 * 1024)
            )
        } catch {
            throw ApprovalChannelError("Discord could not be reached.")
        }
        guard (200 ..< 300).contains(response.status) else {
            throw ApprovalChannelError(Self.describe(status: response.status))
        }
        return response
    }

    /// The run record's words for a refusal; never the vendor's body.
    static func describe(status: Int) -> String {
        switch status {
        case 401: "Discord refused the bot token."
        case 403: "The bot may not post in this Discord channel. Check its permissions there."
        case 404: "Discord does not know this channel or message."
        case 429: "Discord is rate limiting the bot. Try again later."
        default: "Discord answered with status \(status)."
        }
    }
}
