// ApprovalConfig — the typed config of the Approval action (ADR 0040 §2, A9).

import Foundation

/// A9 Approval: pauses the run until a person answers Approve or Deny through an approval channel, or until
/// `timeout` passes and `on_timeout` picks the port (ADR 0040 §2). The executor (FlowServices `Approvals/`)
/// renders the text, posts the question and returns ``ExecutionResult/suspended(_:)``; the runner resumes the
/// run through ``RunCoordinator/resume(runID:decision:executionID:)``.
public struct ApprovalConfig: ActionConfig {
    /// Which port a run takes when nobody answers in time (ADR 0040 §2 `on_timeout`).
    public enum OnTimeout: String, CaseIterable, Sendable, Hashable {
        case denied
        case approved

        /// The output port this choice routes to.
        public var port: Port {
            switch self {
            case .denied: .denied
            case .approved: .approved
            }
        }
    }

    /// How long the question stays open (ADR 0040 §2 `timeout`, Delay's grammar).
    public enum Timeout: Sendable, Hashable {
        /// A fixed duration, already checked against ``ApprovalConfig/timeoutRange``.
        case literal(DurationLiteral)
        /// A duration template, rendered and checked by ``ApprovalConfig/timeoutSeconds(context:)``.
        case template(String)
    }

    /// The two button titles (ADR 0040 §2 `labels`); each may be a template.
    public struct Labels: Sendable, Hashable {
        public var approve: TemplateField
        public var deny: TemplateField

        public init(approve: TemplateField, deny: TemplateField) {
            self.approve = approve
            self.deny = deny
        }
    }

    public static let actionType = ActionType.approval

    /// The built-in channel every Mac has: this Mac's notifications (ADR 0040 §4).
    public static let macChannel = "mac"
    /// The `timeout` when the key is absent: 10 minutes.
    public static let defaultTimeoutSeconds: Double = 600
    /// The allowed `timeout`: 30 seconds to 7 days (ADR 0040 §2).
    public static let timeoutRange: ClosedRange<Double> = 30 ... 7 * 86400
    /// The longest button title, in characters (ADR 0040 §2).
    public static let labelLimit = 24
    /// Rendered question text beyond this many characters is truncated with "…" (Discord's limit, ADR 0040 §2).
    public static let textLimit = 2000
    /// The button titles when `labels` is absent.
    public static let defaultLabels = Labels(approve: TemplateField(raw: "Approve"), deny: TemplateField(raw: "Deny"))

    /// The approval channel's slug from Settings › Approval channels; `mac` when absent. Channels are per Mac,
    /// so an unknown slug is a run-time `approval_channel_unknown`, not a config issue.
    public var channel: String
    /// The question's first line; may be a template. At least one of `title` and `body` is set.
    public var title: TemplateField?
    /// The question's text; may be a template.
    public var body: TemplateField?
    /// How long the question stays open.
    public var timeout: Timeout
    /// The port taken when nobody answers; `denied` when absent.
    public var onTimeout: OnTimeout
    /// Vendor user ids who may answer; empty means the channel's own list. Ignored on `mac`.
    public var responders: [String]
    /// The button titles.
    public var labels: Labels

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    /// The event emitted on either port (ADR 0040 §2 "Emits"); see ``ApprovalDecision/event``.
    public static let declaredOutputShape: JSONValue = [
        "decision": ShapeLeaf.string,
        "decided_by": ["channel": ShapeLeaf.string, "id": ShapeLeaf.string, "name": ShapeLeaf.string],
        "decided_at": ShapeLeaf.string,
        "waited_ms": ShapeLeaf.number,
        "comment": ShapeLeaf.string,
        "channel": ShapeLeaf.string,
    ]

    /// The `on_timeout` of a raw config, `denied` when it is absent or unreadable — what the runner uses to
    /// route a timeout even for a config that no longer validates.
    public static func onTimeout(in config: [String: JSONValue]) -> OnTimeout {
        config["on_timeout"]?.stringValue.flatMap(OnTimeout.init(rawValue:)) ?? .denied
    }

    /// The timeout in seconds, rendering a template against `context` (ADR 0040 §2). Throws `invalid_config`
    /// when the rendered text is not a duration or lies outside ``timeoutRange``, or a `TemplateError`.
    public func timeoutSeconds(context: [String: JSONValue]) throws -> TimeInterval {
        switch timeout {
        case let .literal(literal):
            return literal.seconds
        case let .template(source):
            let rendered = try Template.render(source, context: context)
            let seconds: Double
            do {
                seconds = try DurationLiteral(rendered).seconds
            } catch {
                throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: "timeout " + error.message)
            }
            if let message = Self.rangeMessage(seconds) {
                throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: "timeout " + message)
            }
            return seconds
        }
    }

    private static func rangeMessage(_ seconds: Double) -> String? {
        timeoutRange.contains(seconds) ? nil : "must be between 30s and 7d."
    }

    private init(reading reader: inout ConfigReader) {
        let channelName = reader.string("channel") ?? ""
        channel = channelName.allSatisfy(\.isWhitespace) ? Self.macChannel : channelName
        let known = reader.issues.count
        title = reader.template("title")
        body = reader.template("body")
        let hasText = [title, body].contains { !($0?.raw.allSatisfy(\.isWhitespace) ?? true) }
        if !hasText, reader.issues.count == known {
            reader.report("title", "an approval needs a title or a body.")
        }
        timeout = Self.timeout(reader.value("timeout"), &reader)
        onTimeout = reader.choice("on_timeout", default: .denied)
        responders = reader.stringList("responders") ?? []
        labels = Self.labels(&reader)
    }

    private static func timeout(_ value: JSONValue?, _ reader: inout ConfigReader) -> Timeout {
        let fallback = Timeout.literal(DurationLiteral.approvalDefault)
        guard let value else { return fallback }
        if TemplateField.isTemplate(value), let text = value.stringValue {
            return .template(text)
        }
        do {
            let literal = try DurationLiteral(value)
            if let message = rangeMessage(literal.seconds) {
                reader.report("timeout", message)
                return fallback
            }
            return .literal(literal)
        } catch {
            reader.report("timeout", error.message)
            return fallback
        }
    }

    private static func labels(_ reader: inout ConfigReader) -> Labels {
        guard let members = reader.object("labels") else { return defaultLabels }
        var nested = ConfigReader(members, prefix: reader.path("labels"))
        func label(_ key: String, _ fallback: TemplateField) -> TemplateField {
            guard let field = nested.template(key), !field.raw.allSatisfy(\.isWhitespace) else { return fallback }
            if !field.isTemplate, field.raw.count > labelLimit {
                nested.report(key, "must be at most \(labelLimit) characters.")
            }
            return field
        }
        let result = Labels(approve: label("approve", defaultLabels.approve), deny: label("deny", defaultLabels.deny))
        reader.absorb(nested)
        return result
    }
}

extension DurationLiteral {
    /// Ten minutes, the Approval `timeout` default (ADR 0040 §2).
    static let approvalDefault: DurationLiteral = {
        guard let value = try? DurationLiteral(seconds: ApprovalConfig.defaultTimeoutSeconds) else {
            preconditionFailure("600 seconds is a valid duration")
        }
        return value
    }()
}
