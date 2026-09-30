// DelayConfig — the typed config of the Delay action (PRD §7.2 A5).

import Foundation

/// A5 Delay: waits before continuing; does not survive an app restart in MVP (PRD §7.2 A5; field kinds from
/// `mockups/shared/sample-flow.js` `ACTION_TYPES.delay`).
public struct DelayConfig: ActionConfig {
    /// What the delay waits for: exactly one of `duration` and `until` (PRD §7.2 A5).
    public enum Wait: Sendable, Hashable {
        /// A fixed duration (`30s`, `5m`, `2h`, seconds).
        case duration(DurationLiteral)
        /// A duration template, parsed with ``DurationLiteral`` once rendered.
        case durationTemplate(String)
        /// An ISO-8601 instant, or a template rendering to one (`until`, "alternative").
        case until(TemplateField)
    }

    public static let actionType = ActionType.delay

    /// What the delay waits for.
    public var wait: Wait

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    public static let declaredOutputShape: JSONValue = [
        "delayed_ms": ShapeLeaf.number,
        "resumed_at": ShapeLeaf.string,
    ]

    private init(reading reader: inout ConfigReader) {
        switch (reader.value("duration"), reader.value("until")) {
        case (nil, nil):
            reader.report("duration", "is required (or until).")
            wait = .durationTemplate("")
        case (.some, .some):
            reader.report("until", "use duration or until, not both.")
            wait = .durationTemplate("")
        case let (duration?, nil):
            wait = Self.duration(duration, &reader)
        case (nil, .some):
            let field = reader.template("until", required: true) ?? TemplateField(raw: "")
            if !field.raw.isEmpty, !field.isTemplate, Self.instant(field.raw) == nil {
                reader.report(
                    "until",
                    "expected an ISO-8601 time such as 2026-09-30T18:30:00Z, got "
                        + JSONValue.quote(field.raw) + "."
                )
            }
            wait = .until(field)
        }
    }

    private static func duration(_ value: JSONValue, _ reader: inout ConfigReader) -> Wait {
        if TemplateField.isTemplate(value), let text = value.stringValue {
            return .durationTemplate(text)
        }
        do {
            return try .duration(DurationLiteral(value))
        } catch {
            reader.report("duration", error.message)
            return .durationTemplate("")
        }
    }

    /// Parses an ISO-8601 instant with or without fractional seconds.
    static func instant(_ text: String) -> Date? {
        let plain = Date.ISO8601FormatStyle()
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? plain.parse(text)) ?? (try? fractional.parse(text))
    }
}
