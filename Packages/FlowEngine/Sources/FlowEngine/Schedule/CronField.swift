// CronField — one of the five fields of a cron expression, parsed to a bit set (ADR 0024 "Cron").
//
// Hand-written and linear: a field is split on `,`, each item on its single `/` and `-`, and every piece is a
// run of ASCII digits or a three-letter name. No regular expressions.

/// The set of values one cron field matches, one bit per value (ADR 0024).
struct CronField: Sendable, Hashable {
    /// Which of the five positions a field occupies, with its range and names (ADR 0024).
    enum Kind: Sendable, CaseIterable {
        case minute, hour, dayOfMonth, month, dayOfWeek

        var lowerBound: Int {
            switch self {
            case .minute, .hour, .dayOfWeek: 0
            case .dayOfMonth, .month: 1
            }
        }

        /// `7` is accepted for day of week and folded onto `0`: both are Sunday (ADR 0024).
        var upperBound: Int {
            switch self {
            case .minute: 59
            case .hour: 23
            case .dayOfMonth: 31
            case .month: 12
            case .dayOfWeek: 7
            }
        }

        var label: String {
            switch self {
            case .minute: "minute"
            case .hour: "hour"
            case .dayOfMonth: "day of month"
            case .month: "month"
            case .dayOfWeek: "day of week"
            }
        }

        /// Three-letter names, case-insensitive, indexed from `lowerBound` (Vixie cron).
        var names: [String] {
            switch self {
            case .month: ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
            case .dayOfWeek: ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            case .minute, .hour, .dayOfMonth: []
            }
        }
    }

    /// Bit `n` set ⇔ value `n` matches.
    let bits: UInt64
    /// The field text starts with `*` (`*`, `*/15`). Vixie cron treats such a day-of-month or day-of-week
    /// field as unrestricted when choosing between AND and OR (ADR 0024).
    let isWildcard: Bool

    func contains(_ value: Int) -> Bool {
        bits & (1 << UInt64(value)) != 0
    }

    // MARK: - Parsing

    static func parse(_ text: Substring, kind: Kind) throws(CronError) -> CronField {
        var bits: UInt64 = 0
        for item in text.split(separator: ",", omittingEmptySubsequences: false) {
            bits |= try parseItem(item, kind: kind)
        }
        if kind == .dayOfWeek, bits & (1 << 7) != 0 {
            bits = (bits | 1) & ~(1 << 7)
        }
        return CronField(bits: bits, isWildcard: text.first == "*")
    }

    /// One list item: `*`, `n`, `a-b`, optionally followed by `/step` (`*` or a range only).
    private static func parseItem(_ item: Substring, kind: Kind) throws(CronError) -> UInt64 {
        guard !item.isEmpty else {
            throw CronError(code: .emptyItem, message: "The \(kind.label) field has an empty list item.")
        }
        var base = item
        var step = 1
        let hasStep = item.contains("/")
        if let slash = item.firstIndex(of: "/") {
            base = item[..<slash]
            step = try parseStep(item[item.index(after: slash)...], kind: kind)
        }
        let low: Int
        let high: Int
        if base == "*" {
            low = kind.lowerBound
            high = kind.upperBound
        } else if let dash = base.firstIndex(of: "-") {
            low = try parseValue(base[..<dash], kind: kind)
            high = try parseValue(base[base.index(after: dash)...], kind: kind)
            guard low <= high else {
                throw CronError(
                    code: .invalidRange,
                    message: "The \(kind.label) range \"\(base)\" starts after it ends."
                )
            }
        } else {
            low = try parseValue(base, kind: kind)
            high = low
            guard !hasStep else {
                throw CronError(
                    code: .invalidStep,
                    message: "The \(kind.label) step in \"\(item)\" needs * or a range before the /."
                )
            }
        }
        var bits: UInt64 = 0
        for value in stride(from: low, through: high, by: step) {
            bits |= 1 << UInt64(value)
        }
        return bits
    }

    private static func parseStep(_ text: Substring, kind: Kind) throws(CronError) -> Int {
        guard isDigits(text), let step = Int(text), step > 0 else {
            throw CronError(
                code: .invalidStep,
                message: "The \(kind.label) step \"\(text)\" must be a whole number of at least 1."
            )
        }
        return step
    }

    /// A number in the field's range or one of its names.
    private static func parseValue(_ text: Substring, kind: Kind) throws(CronError) -> Int {
        if isDigits(text) {
            let value = Int(text) ?? Int.max
            guard value >= kind.lowerBound, value <= kind.upperBound else {
                throw CronError(
                    code: .outOfRange,
                    message: "The \(kind.label) value \(text) is outside \(kind.lowerBound)–\(kind.upperBound)."
                )
            }
            return value
        }
        if let index = kind.names.firstIndex(of: text.lowercased()) {
            return index + kind.lowerBound
        }
        if text.contains(where: { "LlWw#?".contains($0) }) {
            throw CronError(
                code: .unsupported,
                message: "\"\(text)\" uses L, W, # or ?, which this cron dialect does not support."
            )
        }
        throw CronError(code: .invalidValue, message: "The \(kind.label) value \"\(text)\" is not valid.")
    }

    private static func isDigits(_ text: Substring) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
