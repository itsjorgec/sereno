// SlackApprovalChannel — the `slack` approval channel (ADR 0040 §4(b), D-146, D-148): posts the question with
// `chat.postMessage` and Block Kit (the title in bold, the body, the "Sereno · <Flow> · answer within …" line, Approve
// `primary` and Deny `danger` buttons whose `value` is the one-time token), replaces it with `chat.update` once the
// question closes (buttons gone, the outcome as the last line), and sends "Already answered …" / "Only … can answer
// this." to the clicker only through the click's `response_url`. The bot token is read from the Keychain by the
// credential name in the channel's config at use and kept for the call only; it never reaches an error or a log.

import FlowEngine
import FlowStore
import Foundation

/// Sends approval questions to one Slack workspace channel through the Web API.
public struct SlackApprovalChannel: ApprovalChannel {
    /// The default credential names (D-146), used when the channel's config leaves them out.
    public static let defaultBotTokenCredential = "slack_approvals"
    public static let defaultSigningSecretCredential = "slack_approvals_signing"
    /// The Web API base; tests use the default with a scripted transport, nothing contacts Slack.
    public static let apiBase = "https://slack.com/api/"
    /// The only host a `response_url` may point at (defence in depth: the URL comes from a signed payload).
    static let responseURLHost = "hooks.slack.com"
    /// Each Web API call gives up after this long (the run waits on the post).
    static let timeout: TimeInterval = 10

    public var kind: ApprovalChannelRecord.Kind {
        .slack
    }

    let transport: any HTTPTransport
    let secrets: any SecretStore
    let wording: ApprovalWording

    public init(transport: any HTTPTransport, secrets: any SecretStore, wording: ApprovalWording = ApprovalWording()) {
        self.transport = transport
        self.secrets = secrets
        self.wording = wording
    }

    // MARK: - ApprovalChannel

    public func post(_ question: ApprovalQuestion) async throws -> JSONValue {
        let channelID = try Self.channelID(question.channel)
        let footer = wording.openFooter(flowName: question.flowName, timeout: question.timeout)
        var blocks = SlackBlocks.question(title: question.title, body: question.body, flowName: question.flowName)
        blocks.append(SlackBlocks.footer(footer))
        blocks.append(SlackBlocks.buttons(labels: question.labels, token: question.token))
        let reply = try await call("chat.postMessage", channel: question.channel, body: [
            "channel": .string(channelID),
            "text": .string(SlackBlocks.fallback(title: question.title, flowName: question.flowName)),
            "blocks": .array(blocks),
            "unfurl_links": false,
            "unfurl_media": false,
        ])
        guard let ts = reply["ts"]?.stringValue, !ts.isEmpty else {
            throw ApprovalChannelError("Slack accepted the message but did not say where it is.")
        }
        return ["channel": .string(reply["channel"]?.stringValue ?? channelID), "ts": .string(ts)]
    }

    public func update(_ message: ApprovalMessage, outcome: ApprovalMessageOutcome) async throws {
        guard let reference = message.messageRef, let channelID = reference["channel"]?.stringValue,
              let ts = reference["ts"]?.stringValue
        else { return }
        let timeout = message.expiresAt.timeIntervalSince(message.requestedAt)
        var blocks = SlackBlocks.question(title: message.title, body: message.body, flowName: message.flowName)
        blocks.append(SlackBlocks.footer(wording.closedFooter(outcome, timeout: timeout)))
        _ = try await call("chat.update", channel: message.channel, body: [
            "channel": .string(channelID),
            "ts": .string(ts),
            "text": .string(SlackBlocks.fallback(title: message.title, flowName: message.flowName)),
            "blocks": .array(blocks),
        ])
    }

    /// `replyRef` is the click's `response_url` (a string), as ``SlackInboundHandler`` captured it.
    public func replyEphemerally(_ reply: ApprovalEphemeralReply, replyRef: JSONValue) async throws {
        guard let text = replyRef.stringValue, let url = URL(string: text), url.scheme == "https",
              url.host?.lowercased() == Self.responseURLHost
        else { throw ApprovalChannelError("The Slack reply address is not one Slack gives.") }
        let body: JSONValue = [
            "response_type": "ephemeral",
            "replace_original": false,
            "text": .string(SlackBlocks.escape(reply.text, keepingMentions: true)),
        ]
        let response = try await send(Self.request(url: url, body: body, token: nil))
        guard (200 ..< 300).contains(response.status) else {
            throw ApprovalChannelError("Slack refused the reply (HTTP \(response.status)).")
        }
    }

    // MARK: - Web API

    /// The channel id from the config (`C…`).
    static func channelID(_ channel: ApprovalChannelRecord) throws -> String {
        let value = channel.config["channel_id"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !value.isEmpty else { throw ApprovalChannelError("The Slack channel has no channel ID.") }
        return value
    }

    /// Calls `method` with the channel's bot token and returns the reply object when Slack says `ok`.
    private func call(_ method: String, channel: ApprovalChannelRecord, body: JSONValue) async throws -> JSONValue {
        let name = channel.config["bot_token"]?.stringValue ?? Self.defaultBotTokenCredential
        let token: String?
        do {
            token = try await secrets.secret(named: name)
        } catch {
            throw ApprovalChannelError("The Slack bot token could not be read from the Keychain.")
        }
        guard let token, !token.isEmpty else {
            throw ApprovalChannelError("The Slack bot token is not in Credentials.")
        }
        guard let url = URL(string: Self.apiBase + method) else {
            throw ApprovalChannelError("The Slack address is not valid.")
        }
        let response = try await send(Self.request(url: url, body: body, token: token))
        if response.status == 429 {
            throw ApprovalChannelError("Slack is limiting requests; try again in a minute.")
        }
        guard (200 ..< 300).contains(response.status) else {
            throw ApprovalChannelError("Slack answered HTTP \(response.status).")
        }
        guard let reply = try? JSONDecoder().decode(JSONValue.self, from: response.body), reply.objectValue != nil
        else { throw ApprovalChannelError("Slack's answer was not readable.") }
        guard reply["ok"]?.boolValue == true else {
            throw ApprovalChannelError("Slack refused the request (\(Self.errorCode(reply["error"]?.stringValue))).")
        }
        return reply
    }

    private func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        do {
            return try await transport.perform(
                request, options: HTTPTransportOptions(timeout: Self.timeout, followRedirects: false)
            )
        } catch HTTPTransportError.timeout {
            throw ApprovalChannelError("Slack did not answer within \(Int(Self.timeout)) seconds.")
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ApprovalChannelError("Slack could not be reached.")
        }
    }

    static func request(url: URL, body: JSONValue, token: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = HTTPResponseWriter.encode(body)
        return request
    }

    /// Slack's `error` code (`channel_not_found`, `invalid_auth`, `not_in_channel`) when it has that shape, so the run
    /// record says why; anything else is not echoed.
    static func errorCode(_ code: String?) -> String {
        guard let code, !code.isEmpty, code.utf8.count <= 64,
              code.utf8.allSatisfy({ (0x61 ... 0x7A).contains($0) || $0 == 0x5F || (0x30 ... 0x39).contains($0) })
        else { return "unknown error" }
        return code
    }
}

/// The Block Kit pieces of a question (D-148). Text the Flow rendered is escaped (`&`, `<`, `>`), so it can never
/// mention `@channel`, link or break out of the formatting.
enum SlackBlocks {
    /// Slack's limit on a section's text.
    static let sectionLimit = 3000

    /// The title in bold, then the body; the Flow name stands in when both are blank.
    static func question(title: String?, body: String?, flowName: String) -> [JSONValue] {
        let title = nonBlank(title)
        let body = nonBlank(body)
        var blocks: [JSONValue] = []
        if let heading = title ?? (body == nil ? flowName : nil) {
            blocks.append(section("*" + escape(heading) + "*"))
        }
        if let body {
            blocks.append(section(escape(body)))
        }
        return blocks
    }

    /// The small last line ("Sereno · Porch light · answer within 10 minutes", or the outcome).
    static func footer(_ text: String) -> JSONValue {
        ["type": "context", "elements": [["type": "mrkdwn", "text": .string(escape(text, keepingMentions: true))]]]
    }

    /// Approve (`primary`) and Deny (`danger`), each carrying the token as its `value`.
    static func buttons(labels: PendingApproval.Labels, token: String) -> JSONValue {
        func button(_ id: String, _ label: String, _ style: String) -> JSONValue {
            [
                "type": "button", "action_id": .string(id), "value": .string(token), "style": .string(style),
                "text": ["type": "plain_text", "text": .string(String(label.prefix(75))), "emoji": false],
            ]
        }
        return [
            "type": "actions", "block_id": "sereno_approval",
            "elements": [
                button(SlackInboundHandler.approveAction, labels.approve, "primary"),
                button(SlackInboundHandler.denyAction, labels.deny, "danger"),
            ],
        ]
    }

    /// The notification text Slack shows where blocks cannot be drawn.
    static func fallback(title: String?, flowName: String) -> String {
        escape(nonBlank(title) ?? flowName)
    }

    private static func section(_ text: String) -> JSONValue {
        ["type": "section", "text": ["type": "mrkdwn", "text": .string(String(text.prefix(sectionLimit)))]]
    }

    private static func nonBlank(_ text: String?) -> String? {
        guard let text, !text.allSatisfy(\.isWhitespace) else { return nil }
        return text
    }

    /// Slack's three control characters, escaped. `keepingMentions` leaves `<@U…>` user mentions (built by
    /// ``ApprovalWording`` from vendor ids) intact so Slack shows the person's name.
    static func escape(_ text: String, keepingMentions: Bool = false) -> String {
        var result = ""
        var rest = Substring(text)
        while let first = rest.first {
            if keepingMentions, first == "<", let mention = leadingMention(rest) {
                result += mention
                rest = rest.dropFirst(mention.count)
                continue
            }
            switch first {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            default: result.append(first)
            }
            rest = rest.dropFirst()
        }
        return result
    }

    /// `<@U…>` at the start of `text` when the id is letters and digits only.
    private static func leadingMention(_ text: Substring) -> String? {
        guard text.hasPrefix("<@"), let end = text.firstIndex(of: ">") else { return nil }
        let id = text[text.index(text.startIndex, offsetBy: 2) ..< end]
        guard !id.isEmpty, id.count <= 32, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            return nil
        }
        return String(text[...end])
    }
}
