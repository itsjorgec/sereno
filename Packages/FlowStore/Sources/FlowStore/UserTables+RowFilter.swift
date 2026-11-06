// UserTables+RowFilter — one filter of the Data tab and of every section table (D-33, D-103): the column, the
// operator offered for the column's type, and its value(s). The SQL for it is in `UserTables+Query.swift` and, for the
// value-list and day operators (D-106), `UserTables+ValueList.swift`.

import Foundation

/// One filter chip, `column · operator · value` (DESIGN §10).
///
/// "is any of" / "is none of" (D-106, the header menus' checklists) carry their list in ``values`` rather than in
/// ``value``: one entry per ticked value, `nil` for the "(Empty)" entry (NULL or empty text). Entries are the keys the
/// value lists produce (``RowListSQL``): text as written, a number in its shortest decimal form (`12`, `21.5`),
/// a boolean as `true` / `false`, a date as its local day (`2026-11-06`, ``RowListSQL/dayKey(of:timeZone:)``). Every
/// other operator leaves ``values``
/// empty. Filters are not persisted or exported anywhere (D-103): they live for the window in the tables' models.
public struct RowFilter: Sendable, Hashable, Identifiable {
    /// The operators a column type offers (DESIGN §10 "operators per column type"; mockup 04 `OPS`).
    public enum Operator: String, Sendable, Hashable, CaseIterable {
        case equals = "is", notEquals = "is_not", contains, startsWith = "starts", isEmpty = "empty"
        case isNotEmpty = "not_empty"
        case eq, ne, gt, ge, lt, le, between
        case isTrue = "is_true", isFalse = "is_false"
        case before, after, last24Hours = "last24", last7Days = "last7d"
        case keyExists = "key_exists"
        /// The value checklist (D-106): the row's value is one of ``RowFilter/values`` / none of them.
        case isAnyOf = "any_of", isNoneOf = "none_of"
        /// The user's local calendar day of `now` (D-106; ``RowListSQL`` "Days").
        case today
        case last30Days = "last30d"
        /// Whole local days from ``RowFilter/value`` to ``RowFilter/secondValue`` (`yyyy-MM-dd` keys, both included;
        /// either may be empty for an open end, not both): the header menu's From / To (D-106).
        case onDays = "on_days"

        /// The operators for `type`, in menu order; the first is the default. A JSON column has no value list.
        public static func operators(for type: ColumnType) -> [Operator] {
            switch type {
            case .text: [.equals, .notEquals, .isAnyOf, .isNoneOf, .contains, .startsWith, .isEmpty, .isNotEmpty]
            case .number: [.eq, .ne, .gt, .ge, .lt, .le, .between, .isAnyOf, .isNoneOf]
            case .boolean: [.isTrue, .isFalse, .isAnyOf, .isNoneOf]
            case .datetime:
                [
                    .before, .after, .between, .onDays, .today, .last24Hours, .last7Days, .last30Days, .isAnyOf,
                    .isNoneOf,
                ]
            case .json: [.keyExists]
            }
        }

        /// "is any of" / "is none of": the operator reads ``RowFilter/values``, not ``RowFilter/value``.
        public var takesValueList: Bool {
            self == .isAnyOf || self == .isNoneOf
        }

        /// The operators whose SQL is ``RowListSQL/condition(_:expression:type:column:now:)`` (lists and local days).
        public var isListOrDayOperator: Bool {
            takesValueList || self == .today || self == .last30Days || self == .onDays
        }

        /// The chip and menu label.
        public var label: String {
            switch self {
            case .equals: "is"
            case .notEquals: "is not"
            case .contains: "contains"
            case .startsWith: "starts with"
            case .isEmpty: "is empty"
            case .isNotEmpty: "is not empty"
            case .eq: "="
            case .ne: "≠"
            case .gt: ">"
            case .ge: "≥"
            case .lt: "<"
            case .le: "≤"
            case .between: "between"
            case .isTrue: "is true"
            case .isFalse: "is false"
            case .before: "before"
            case .after: "after"
            case .last24Hours: "last 24 h"
            case .last7Days: "last 7 d"
            case .keyExists: "key exists"
            case .isAnyOf: "is any of"
            case .isNoneOf: "is none of"
            case .today: "today"
            case .last30Days: "last 30 days"
            case .onDays: "on"
            }
        }

        /// How many typed values the operator takes: 0, 1, or 2 (`between`). A list operator takes none here; its
        /// list is ``RowFilter/values``.
        public var valueCount: Int {
            switch self {
            case .isEmpty, .isNotEmpty, .isTrue, .isFalse, .last24Hours, .last7Days, .today, .last30Days, .isAnyOf,
                 .isNoneOf: 0
            case .between, .onDays: 2
            default: 1
            }
        }
    }

    public var id: UUID
    public var column: String
    public var op: Operator
    public var value: String
    /// The upper bound of `between`.
    public var secondValue: String
    /// The list of "is any of" / "is none of", in the order the checklist showed it; `nil` is "(Empty)".
    public var values: [String?]

    public init(
        id: UUID = UUID(), column: String, op: Operator, value: String = "", secondValue: String = "",
        values: [String?] = []
    ) {
        self.id = id
        self.column = column
        self.op = op
        self.value = value
        self.secondValue = secondValue
        self.values = values
    }
}
