// TableDayInput — what a person types in a header menu's From / To (and the Filter editor's "on" fields), read as
// a day (D-106). Accepted: `2026-11-06` and `2026-11-6` (year first, any single separator: `2026/11/6`), and the
// numeric date of the user's locale in its own order (`11/6/2026` in the US, `6/11/2026` in Britain, `6.11.2026` in
// Germany), with a four- or two-digit year (`26` is 2026). Anything else, or a day the calendar does not have
// (`2026-02-30`), is unreadable and the menu says so under the field instead of ignoring it. Pure; the locale is
// injected so tests are deterministic.
//
// Also `TableValueKey`: a value key compared as SQLite compares text (Unicode scalars, the BINARY collation), not
// with Swift's canonical equivalence, so "Café" and "Cafe" + U+0301 stay two values in every set the checklist keeps.

import FlowStore
import Foundation

enum TableDayInput: Equatable {
    /// Nothing typed (an open end).
    case empty
    /// A day key, `yyyy-MM-dd`.
    case day(String)
    /// Text that is not a day.
    case unreadable(String)

    static func parse(_ text: String, locale: Locale = .current) -> TableDayInput {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .empty }
        let groups = trimmed.split { !$0.isNumber }.map(String.init)
        let separators = trimmed.filter { !$0.isNumber }
        guard groups.count == 3, groups.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.count <= 4 }),
              separators.count == 2, Set(separators).count == 1
        else { return .unreadable(trimmed) }
        let numbers = groups.compactMap { Int($0) }
        guard numbers.count == 3 else { return .unreadable(trimmed) }
        let order = groups[0].count == 4 ? ["y", "M", "d"] : numericOrder(locale)
        var parts: [String: (value: Int, digits: Int)] = [:]
        for (index, field) in order.enumerated() {
            parts[field] = (numbers[index], groups[index].count)
        }
        guard let year = parts["y"], let month = parts["M"], let day = parts["d"],
              year.digits == 4 || year.digits == 2, month.digits <= 2, day.digits <= 2
        else { return .unreadable(trimmed) }
        let fullYear = year.digits == 2 ? 2000 + year.value : year.value
        let key = String(format: "%04d-%02d-%02d", fullYear, month.value, day.value)
        return RowListSQL.isDayKey(key) ? .day(key) : .unreadable(trimmed)
    }

    /// The order of year, month and day in the locale's numeric date ("M/d/y" → M, d, y); year-first when the
    /// locale's pattern cannot be read.
    static func numericOrder(_ locale: Locale) -> [String] {
        let pattern = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? ""
        var order: [String] = []
        for character in pattern {
            let field = switch character {
            case "y", "Y", "u": "y"
            case "M", "L": "M"
            case "d": "d"
            default: ""
            }
            if !field.isEmpty, !order.contains(field) {
                order.append(field)
            }
        }
        return order.count == 3 ? order : ["y", "M", "d"]
    }

    /// 6 Nov 2026 as the locale writes it numerically ("11/6/2026"), for the message under a field.
    static func example(_ locale: Locale) -> String {
        let values = ["y": "2026", "M": "11", "d": "6"]
        let pattern = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? ""
        let separator = pattern.first { !$0.isLetter && !$0.isWhitespace }.map(String.init) ?? "/"
        return numericOrder(locale).compactMap { values[$0] }.joined(separator: separator)
    }

    /// A value of "before", "after" or "between" on a date column, as typed in the Filter editor: a day in any form
    /// `parse` reads becomes its key (FlowStore reads a bare date as that local day); a full timestamp FlowStore
    /// reads (`2026-11-06T18:00:00Z`) stays as typed (an instant); empty stays empty; `nil` when it is neither (the
    /// field shows `message(for:)`).
    static func boundValue(_ text: String, locale: Locale = .current) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch parse(trimmed, locale: locale) {
        case .empty: return ""
        case let .day(key): return key
        case .unreadable:
            return trimmed.count > 10 && TypeInference.timestamp(from: trimmed) != nil ? trimmed : nil
        }
    }

    /// Whether `op` on a column of `type` takes `boundValue`s.
    static func takesBounds(_ op: RowFilter.Operator, type: ColumnType) -> Bool {
        type == .datetime && (op == .before || op == .after || op == .between)
    }

    /// The message under a field holding `text`.
    static func message(for text: String, locale: Locale = .current) -> String {
        "“\(text)” is not a date. Type a day such as 2026-11-06 or \(example(locale))."
    }
}

/// A value key compared by Unicode scalars, as SQLite's BINARY collation compares text.
struct TableValueKey: Hashable, Sendable {
    let value: String?

    init(_ value: String?) {
        self.value = value
    }

    static func == (lhs: TableValueKey, rhs: TableValueKey) -> Bool {
        switch (lhs.value, rhs.value) {
        case (nil, nil): true
        case let (left?, right?): left.unicodeScalars.elementsEqual(right.unicodeScalars)
        default: false
        }
    }

    func hash(into hasher: inout Hasher) {
        guard let value else {
            hasher.combine(-1)
            return
        }
        hasher.combine(value.unicodeScalars.count)
        for scalar in value.unicodeScalars {
            hasher.combine(scalar.value)
        }
    }
}
