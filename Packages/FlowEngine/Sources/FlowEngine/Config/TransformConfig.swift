// TransformConfig — the typed config of the Transform action (PRD §7.2 A4).

/// A4 Transform: builds a new JSON event from upstream data, with no scripting language (PRD §7.2 A4; field
/// kinds from `mockups/shared/sample-flow.js` `ACTION_TYPES.transform`).
public struct TransformConfig: ActionConfig {
    /// How `template` is read (PRD §7.2 A4 `mode`).
    public enum Mode: String, CaseIterable, Sendable, Hashable {
        /// `template` is a JSON document whose strings may be templates.
        case build
        /// `template` is a single `{{ expression }}`.
        case extract
        /// `template` is a list of paths.
        case pick
    }

    /// The decoded `template` for the chosen mode (PRD §7.2 A4).
    public enum Body: Sendable, Hashable {
        /// A JSON document rendered by `Template.renderValue` (ADR 0022 §2).
        case build(JSONValue)
        /// One expression; its typed value is the output.
        case extract(TemplateField)
        /// Paths (`fetch_weather.body.main.temp`) copied into the output.
        case pick([String])
    }

    public static let actionType = ActionType.transform

    /// The mode; `build` when absent (mockup default).
    public var mode: Mode
    /// The template, decoded for `mode`.
    public var body: Body

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    /// The output is whatever the template builds (PRD §7.2 A4 "Emits: the constructed JSON").
    public static let declaredOutputShape = ShapeLeaf.any

    private init(reading reader: inout ConfigReader) {
        mode = reader.choice("mode", default: .build)
        switch mode {
        case .build:
            body = .build(reader.required("template") ?? .null)
        case .extract:
            let field = reader.template("template", required: true)
            if let field, !field.isTemplate {
                reader.report("template", "expected a {{ expression }} to extract.")
            }
            body = .extract(field ?? TemplateField(raw: ""))
        case .pick:
            _ = reader.required("template")
            reader.rejectEmptyList("template", noun: "path")
            body = .pick(reader.stringList("template") ?? [])
        }
    }
}
