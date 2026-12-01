// ConfigReader — the shared decoding helper behind every typed action config (PRD §7; ADR 0023 §5).
//
// Each `<Type>Config` decodes its raw `[String: JSONValue]` through one reader, which records a `ConfigIssue`
// for every missing required key, wrong JSON type and unknown enum value instead of stopping at the first. A
// JSON `null` reads as an absent key, so an inspector that clears a field by writing `null` behaves like one
// that removes it. Unknown keys are ignored: they include the common `on_error` / `retry` / `timeout_seconds`
// fields (read by `OnErrorPolicy`, D-11) and keys written by later versions.

/// Reads typed values out of one config object, accumulating issues (PRD §7, DESIGN §8 validation banner).
struct ConfigReader {
    /// The object being read.
    let config: [String: JSONValue]
    /// The field path of `config` inside the action config: empty at the top level, `rules[0]` for a rule.
    let prefix: String
    /// Every problem found so far, in read order.
    private(set) var issues: [ConfigIssue] = []

    init(_ config: [String: JSONValue], prefix: String = "") {
        self.config = config
        self.prefix = prefix
    }

    /// Decodes `config` with `decode` and returns its issues (``ActionConfig/issues(in:)``).
    static func issues(in config: [String: JSONValue], _ decode: (inout ConfigReader) -> some Any) -> [ConfigIssue] {
        var reader = ConfigReader(config)
        _ = decode(&reader)
        return reader.issues
    }

    /// Decodes `config` with `decode`; `nil` when any issue was found (``ActionConfig/init(config:)``).
    static func decode<T>(_ config: [String: JSONValue], _ decode: (inout ConfigReader) -> T) -> T? {
        var reader = ConfigReader(config)
        let value = decode(&reader)
        return reader.issues.isEmpty ? value : nil
    }

    // MARK: - Paths and issues

    /// The full field path of `key`, in `FlowIssue.field` notation (`rules[0].operator`).
    func path(_ key: String) -> String {
        prefix.isEmpty ? key : prefix + "." + key
    }

    /// Records an issue on `key` (a key of this object).
    mutating func report(_ key: String, _ message: String) {
        issues.append(ConfigIssue(field: path(key), message: message))
    }

    /// Records an issue on an already-built field path.
    mutating func report(field: String, _ message: String) {
        issues.append(ConfigIssue(field: field, message: message))
    }

    /// Appends the issues of a nested reader.
    mutating func absorb(_ nested: ConfigReader) {
        issues += nested.issues
    }

    // MARK: - Raw access

    /// The value under `key`, or `nil` when it is absent or JSON `null`.
    func value(_ key: String) -> JSONValue? {
        guard let value = config[key], !value.isNull else { return nil }
        return value
    }

    /// The value under `key`, reporting "is required" when it is absent.
    mutating func required(_ key: String) -> JSONValue? {
        guard let value = value(key) else {
            report(key, "is required.")
            return nil
        }
        return value
    }

    /// Reports a wrong JSON type on `key`.
    mutating func reportType(_ key: String, expected: String, got value: JSONValue) {
        report(key, "expected \(expected), got \(value.typeName).")
    }

    // MARK: - Scalars

    /// A string; `required` also rejects an empty or all-whitespace string.
    mutating func string(_ key: String, required isRequired: Bool = false) -> String? {
        guard let value = isRequired ? required(key) : value(key) else { return nil }
        guard let text = value.stringValue else {
            reportType(key, expected: "a string", got: value)
            return nil
        }
        if isRequired, text.allSatisfy(\.isWhitespace) {
            report(key, "must not be empty.")
            return nil
        }
        return text
    }

    /// A templated text field: a string kept raw for the runner to render (ADR 0022 §2).
    mutating func template(_ key: String, required isRequired: Bool = false) -> TemplateField? {
        string(key, required: isRequired).map(TemplateField.init(raw:))
    }

    /// A boolean with a default.
    mutating func bool(_ key: String, default fallback: Bool) -> Bool {
        guard let value = value(key) else { return fallback }
        guard let flag = value.boolValue else {
            reportType(key, expected: "a boolean", got: value)
            return fallback
        }
        return flag
    }

    /// A whole number, at least `minimum` when given; `nil` when absent or invalid.
    mutating func integer(_ key: String, minimum: Int? = nil) -> Int? {
        guard let value = value(key) else { return nil }
        guard let number = value.intValue else {
            reportType(key, expected: "a whole number", got: value)
            return nil
        }
        if let minimum, number < minimum {
            report(key, "must be at least \(minimum), got \(number).")
            return nil
        }
        return number
    }

    /// One case of a closed set of string values, `fallback` when absent.
    mutating func choice<E: RawRepresentable & CaseIterable>(_ key: String, default fallback: E) -> E
        where E.RawValue == String
    {
        guard let value = value(key) else { return fallback }
        return choice(value, field: path(key)) ?? fallback
    }

    /// One case of a closed set of string values read from `value`, reporting on `field`. With `ignoringCase`,
    /// the text is lowercased before lookup (for sets whose raw values are all lowercase).
    mutating func choice<E: RawRepresentable & CaseIterable>(
        _ value: JSONValue,
        field: String,
        ignoringCase: Bool = false
    ) -> E?
        where E.RawValue == String
    {
        guard let text = value.stringValue else {
            report(field: field, "expected a string, got \(value.typeName).")
            return nil
        }
        guard let result = E(rawValue: ignoringCase ? text.lowercased() : text) else {
            let options = E.allCases.map { JSONValue.quote($0.rawValue) }.joined(separator: ", ")
            report(field: field, "must be one of \(options); got \(JSONValue.quote(text)).")
            return nil
        }
        return result
    }

    // MARK: - Collections

    /// An array of non-empty strings; `nil` when absent or not an array.
    mutating func stringList(_ key: String) -> [String]? {
        guard let value = value(key) else { return nil }
        guard let elements = value.arrayValue else {
            reportType(key, expected: "an array of strings", got: value)
            return nil
        }
        var result: [String] = []
        for (index, element) in elements.enumerated() {
            let field = path(key) + "[\(index)]"
            guard let text = element.stringValue else {
                report(field: field, "expected a string, got \(element.typeName).")
                continue
            }
            guard !text.allSatisfy(\.isWhitespace) else {
                report(field: field, "must not be empty.")
                continue
            }
            result.append(text)
        }
        return result
    }

    /// An array of cases of a closed set; `nil` when absent or not an array. Unknown entries are reported and
    /// dropped. `ignoringCase` as in ``choice(_:field:ignoringCase:)``.
    mutating func choiceList<E: RawRepresentable & CaseIterable>(_ key: String, ignoringCase: Bool = false) -> [E]?
        where E.RawValue == String
    {
        guard let value = value(key) else { return nil }
        guard let elements = value.arrayValue else {
            reportType(key, expected: "an array of strings", got: value)
            return nil
        }
        let base = path(key)
        return elements.enumerated().compactMap { index, element in
            choice(element, field: base + "[\(index)]", ignoringCase: ignoringCase)
        }
    }

    /// Reports an empty array under `key` ("must list at least one `noun`").
    mutating func rejectEmptyList(_ key: String, noun: String) {
        if value(key)?.arrayValue?.isEmpty == true {
            report(key, "must list at least one \(noun).")
        }
    }

    /// A JSON object; `nil` when absent or not an object.
    mutating func object(_ key: String) -> [String: JSONValue]? {
        guard let value = value(key) else { return nil }
        guard let members = value.objectValue else {
            reportType(key, expected: "an object", got: value)
            return nil
        }
        return members
    }

    /// The field path of member `name` of the object under `key`: `headers["X-Api-Key"]` (`FlowIssue.field`).
    func memberPath(_ key: String, _ name: String) -> String {
        path(key) + "[" + JSONValue.quote(name) + "]"
    }
}

/// A config field that may contain `{{ … }}` expressions, kept as written: the runner renders it
/// (ADR 0022 §2) and `Flow.validate()` checks its syntax (ADR 0022 §6), so configs only store it.
public struct TemplateField: Sendable, Hashable {
    /// The field's text exactly as the config stores it.
    public var raw: String

    /// Creates a field from its raw text.
    public init(raw: String) {
        self.raw = raw
    }

    /// Whether the text contains an expression and so must be rendered before use (ADR 0022 §2).
    public var isTemplate: Bool {
        Template.containsExpression(raw)
    }

    /// Whether a config value is a string containing an expression (ADR 0022 §2).
    static func isTemplate(_ value: JSONValue) -> Bool {
        value.stringValue.map(Template.containsExpression) ?? false
    }
}

/// Leaf values of the declared output shapes (PRD §7 "Emits"): the JSON type name the inspector's type badge
/// shows (DESIGN §8), or `any` where the shape is open and admits any sub-path.
enum ShapeLeaf {
    static let string: JSONValue = "string"
    static let number: JSONValue = "number"
    static let boolean: JSONValue = "boolean"
    static let any: JSONValue = "any"

    /// The device summary every device event and device action carries (PRD §7.1 T1, §7.2 A2); `home` is the
    /// home's name (ADR 0041 §5).
    static let device: JSONValue = ["id": string, "name": string, "room": string, "type": string, "home": string]
}
