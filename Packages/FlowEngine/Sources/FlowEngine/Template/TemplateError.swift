// TemplateError — every parse-time and run-time failure of the template language (ADR 0022 §3, PRD §8).
//
// Security (ADR 0022 §7): messages name type names, filter names, operators and identifiers taken from the
// template source only — never a value from the context, which may hold credentials and can end up in a
// run log.

/// A template-language failure with a stable code, a human-readable message and the UTF-16 range of the
/// offending source (ADR 0022 §3). The runner turns a run-time error into the `template_error` action error
/// event (PRD §8).
public struct TemplateError: Error, Sendable, Hashable {
    /// The ADR 0022 §3 error codes; raw values are the snake_case names used in events and exports.
    public enum Code: String, Sendable, Hashable, CaseIterable {
        case unexpectedCharacter = "unexpected_character"
        case unterminatedString = "unterminated_string"
        case unterminatedExpression = "unterminated_expression"
        case unexpectedToken = "unexpected_token"
        case unexpectedEnd = "unexpected_end"
        case unknownFilter = "unknown_filter"
        case filterArity = "filter_arity"
        case nestingTooDeep = "nesting_too_deep"
        case typeMismatch = "type_mismatch"
        case incomparable
        case divisionByZero = "division_by_zero"
        case notFinite = "not_finite"
        case invalidDate = "invalid_date"
        case invalidJSON = "invalid_json"

        /// Whether the code is raised at parse time (a syntax error that blocks import and save, ADR 0022 §6)
        /// rather than at run time.
        public var isSyntaxError: Bool {
            switch self {
            case .unexpectedCharacter, .unterminatedString, .unterminatedExpression, .unexpectedToken,
                 .unexpectedEnd, .unknownFilter, .filterArity, .nestingTooDeep:
                true
            case .typeMismatch, .incomparable, .divisionByZero, .notFinite, .invalidDate, .invalidJSON:
                false
            }
        }
    }

    /// What went wrong (ADR 0022 §3).
    public var code: Code
    /// A human-readable explanation that never contains context values (ADR 0022 §7).
    public var message: String
    /// The UTF-16 span of the template source the error points at (ADR 0022 §3).
    public var range: SourceRange

    /// Creates an error (ADR 0022 §3).
    public init(code: Code, message: String, range: SourceRange) {
        self.code = code
        self.message = message
        self.range = range
    }

    /// Whether this is a parse-time (syntax) error rather than a run-time one (ADR 0022 §3, §6).
    public var isSyntaxError: Bool {
        code.isSyntaxError
    }
}
