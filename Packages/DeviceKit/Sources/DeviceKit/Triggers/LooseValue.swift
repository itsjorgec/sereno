// LooseValue — numeric and loose-equality rules shared by the Device Event conditions and the Device Action
// verify check (PRD §7.1 T1, §7.2 A2; D-17).

import FlowEngine
import Foundation

/// A local copy of FlowEngine's `Operators.numeric`/`Operators.looselyEqual` rule (D-17), which is internal to
/// FlowEngine: a number, or a string that is exactly a JSON number once trimmed, compares numerically; every
/// other pair compares by JSON equality. Kept small and identical so a device reporting `"21.5"` behaves the
/// same in a trigger condition, a verify check, and a Condition action.
enum LooseValue {
    /// RFC 8259 §6: `-? ( 0 | [1-9][0-9]* ) ( . [0-9]+ )? ( [eE] [+-]? [0-9]+ )?`.
    private static let jsonNumberPattern = #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#

    /// The value as a number: a JSON number, or a string holding exactly one; `nil` otherwise.
    static func numeric(_ value: JSONValue) -> Double? {
        switch value {
        case let .number(number):
            return number
        case let .string(text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.range(of: jsonNumberPattern, options: .regularExpression) != nil else { return nil }
            return Double(trimmed)
        case .null, .bool, .array, .object:
            return nil
        }
    }

    /// Numeric equality when both sides are numeric, JSON equality otherwise.
    static func equal(_ lhs: JSONValue, _ rhs: JSONValue) -> Bool {
        if let left = numeric(lhs), let right = numeric(rhs) {
            return left == right
        }
        return lhs == rhs
    }
}
