// NotifyConfig — the typed config of the Notify action (PRD §7.2 A7).

/// A7 Notify: sends a local macOS notification (PRD §7.2 A7; field kinds from `mockups/shared/sample-flow.js`
/// `ACTION_TYPES.notify`).
public struct NotifyConfig: ActionConfig {
    /// Where the notification goes (PRD §7.2 A7 `channel`; MVP: `macos` only).
    public enum Channel: String, CaseIterable, Sendable, Hashable {
        /// A local notification through the system notification centre.
        case macos
    }

    public static let actionType = ActionType.notify

    /// The channel; `macos` when absent.
    public var channel: Channel
    /// The title; may be a template. At least one of `title` and `body` is set.
    public var title: TemplateField?
    /// The body; may be a template.
    public var body: TemplateField?
    /// The sound name (`default`, `none`, or a system sound such as `Glass`); `default` when absent or empty.
    public var sound: String
    /// Button labels; responses arrive in phase 2 (PRD §7.2 A7 `actions[]`).
    public var actions: [String]

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    public static let declaredOutputShape: JSONValue = [
        "channel": ShapeLeaf.string,
        "delivered": ShapeLeaf.boolean,
        "notification_id": ShapeLeaf.string,
    ]

    private init(reading reader: inout ConfigReader) {
        channel = reader.choice("channel", default: .macos)
        let known = reader.issues.count
        title = reader.template("title")
        body = reader.template("body")
        let hasText = [title, body].contains { !($0?.raw.allSatisfy(\.isWhitespace) ?? true) }
        if !hasText, reader.issues.count == known {
            reader.report("title", "a notification needs a title or a body.")
        }
        let soundName = reader.string("sound") ?? ""
        sound = soundName.isEmpty ? "default" : soundName
        actions = reader.stringList("actions") ?? []
    }
}
