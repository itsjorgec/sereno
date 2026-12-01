// NotifyExecutor — the Notify action (PRD §7.2 A7, §13; ADR 0026 §4).

import FlowEngine
import Foundation

/// Executes `notify` actions: renders `title` and `body`, sends through the named channel and emits
/// `{ "channel", "delivered", "notification_id" }`.
///
/// Notify never resolves credentials: a `$credential:` placeholder in either field is `credential_misuse`
/// (the message names the field, never a value), because a notification is shown on screen and lands in
/// Notification Centre (PRD §5.5, ADR 0019). Codes: `invalid_config`, `unknown_channel`, `credential_misuse`,
/// `notifications_denied`.
public struct NotifyExecutor: ActionExecutor {
    /// Codes this executor throws, besides the runner's `invalid_config` (ADR 0023 §3).
    public enum Code {
        public static let unknownChannel = "unknown_channel"
        public static let credentialMisuse = "credential_misuse"
        public static let notificationsDenied = "notifications_denied"
    }

    private let channels: [String: any NotificationChannel]
    private let homeSubtitle: @Sendable (HomeID?) async -> String?

    /// - Parameter homeSubtitle: the subtitle for a Flow in a home: its name when more than one home exists, else
    ///   `nil` (ADR 0041 open question 6). The default adds none.
    public init(
        channels: [any NotificationChannel],
        homeSubtitle: @escaping @Sendable (HomeID?) async -> String? = { _ in nil }
    ) {
        self.channels = Dictionary(channels.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        self.homeSubtitle = homeSubtitle
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let issues = NotifyConfig.issues(in: input.action.config)
        guard issues.isEmpty, let config = NotifyConfig(config: input.action.config) else {
            let detail = issues.map { "\($0.field): \($0.message)" }.joined(separator: " ")
            throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: detail)
        }
        let channelID = config.channel.rawValue
        guard let channel = channels[channelID] else {
            throw ActionError(code: Code.unknownChannel, message: "No notification channel named \(channelID).")
        }
        let title = try render(config.title, field: "title", context: input.context)
        let body = try render(config.body, field: "body", context: input.context)
        guard !(title + body).allSatisfy(\.isWhitespace) else {
            throw ActionError(
                code: ActionError.RunnerCode.invalidConfig,
                message: "title: a notification needs a title or a body."
            )
        }
        let subtitle = await homeSubtitle(input.flow.homeID)
        try Task.checkCancellation()
        let receipt: NotificationReceipt
        do {
            receipt = try await channel.send(NotificationContent(
                title: title, body: body, sound: config.sound,
                threadIdentifier: "\(input.flow.slug.rawValue).\(input.action.slug.rawValue)",
                subtitle: subtitle
            ))
        } catch NotificationChannelError.denied {
            throw ActionError(
                code: Code.notificationsDenied,
                message: "Notifications are not allowed for Sereno. Enable them in System Settings."
            )
        }
        return ExecutionResult(output: [
            "channel": .string(channelID),
            "delivered": .bool(receipt.delivered),
            "notification_id": .string(receipt.notificationID),
        ])
    }

    /// Renders one field to text (`null` and an absent field are empty) and refuses credential placeholders.
    private func render(_ source: TemplateField?, field name: String, context: [String: JSONValue]) throws -> String {
        guard let source else { return "" }
        let text = try Self.text(of: Template.render(source.raw, context: context))
        if CredentialPlaceholderScanner.contains(text) {
            throw ActionError(
                code: Code.credentialMisuse,
                message: "\(name) holds a credential; notifications cannot carry credentials."
            )
        }
        return text
    }

    /// A typed value as notification text: strings as they are, `null` empty, whole numbers without `.0`,
    /// arrays and objects as compact JSON.
    static func text(of value: JSONValue) -> String {
        switch value {
        case .null: ""
        case let .string(text): text
        case let .bool(flag): flag ? "true" : "false"
        case .number: value.intValue.map(String.init) ?? value.description
        case .array, .object: value.description
        }
    }
}
