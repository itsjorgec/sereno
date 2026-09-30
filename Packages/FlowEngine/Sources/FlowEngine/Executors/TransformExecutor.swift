// TransformExecutor — A4 Transform (PRD §7.2 A4; ADR 0022 §2; ADR 0023 §5).

/// Builds a new event from the context (PRD §7.2 A4):
/// - `build` renders the JSON document, every string containing `{{` replaced by its value (ADR 0022 §2);
/// - `extract` emits the typed value of the single expression;
/// - `pick` emits an object keyed by each path's last segment (`fetch_weather.body.main.temp` → `temp`,
///   `items[0]` → `items`), each value the path's value; when two paths share a last segment the later one
///   wins.
public struct TransformExecutor: ActionExecutor {
    public init() {}

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let config = try ActionError.decode(TransformConfig.self, from: input.action)
        switch config.body {
        case let .build(template):
            return try ExecutionResult(output: Template.renderValue(template, context: input.context))
        case let .extract(field):
            return try ExecutionResult(output: Template.render(field.raw, context: input.context))
        case let .pick(paths):
            var picked: [String: JSONValue] = [:]
            for path in paths {
                picked[Self.key(for: path)] = try Template.render("{{ \(path) }}", context: input.context)
            }
            return ExecutionResult(output: .object(picked))
        }
    }

    /// The output key of a `pick` path: its last dotted segment without a trailing `[…]` index; the whole
    /// path when that leaves nothing.
    static func key(for path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        let last = trimmed.split(separator: ".").last.map(String.init) ?? trimmed
        let name = last.split(separator: "[", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        return name.flatMap { $0.isEmpty ? nil : $0 } ?? trimmed
    }
}
