// CronError — why a cron expression was rejected (ADR 0024 "Cron").

/// A cron expression the five-field Vixie dialect does not accept (ADR 0024). `message` names the field and
/// what was expected, and is shown as the `expression` config issue (PRD §8 "validated at edit time").
public struct CronError: Error, Sendable, Hashable {
    public enum Code: String, Sendable, Hashable, CaseIterable {
        /// Not exactly five whitespace-separated fields.
        case fieldCount = "field_count"
        /// An empty list item: `1,,2`, a leading or trailing comma.
        case emptyItem = "empty_item"
        /// Neither a number, `*`, nor a name the field accepts.
        case invalidValue = "invalid_value"
        /// A number outside the field's range (`60` minutes, `13` months).
        case outOfRange = "out_of_range"
        /// A range whose start is after its end (`5-1`).
        case invalidRange = "invalid_range"
        /// A step that is zero, not a number, or applied to a single value (`5/10`).
        case invalidStep = "invalid_step"
        /// Quartz or macro syntax the dialect leaves out: `L`, `W`, `#`, `?`, `@daily` (ADR 0024).
        case unsupported
    }

    public var code: Code
    public var message: String

    public init(code: Code, message: String) {
        self.code = code
        self.message = message
    }
}
