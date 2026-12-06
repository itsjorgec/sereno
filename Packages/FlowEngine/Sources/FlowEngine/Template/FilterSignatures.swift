// FilterSignatures — the filter list with signatures the autocomplete shows after `|` (DESIGN §8, ADR 0004,
// ADR 0022 §4). The rows mirror `Filters.table` and `docs/guides/templates.md` §6; a test keeps the names in step.

/// One filter as the autocomplete lists it: name, argument count and a one-line summary (DESIGN §8 "lists the
/// PRD §8 filters with signatures").
public struct FilterSignature: Sendable, Hashable {
    /// The filter name as typed after `|`.
    public var name: String
    /// The accepted argument counts (ADR 0022 §4: exact).
    public var arity: ClosedRange<Int>
    /// Input to output, one line, no values (ADR 0022 §7).
    public var summary: String
    /// The text the autocomplete inserts: `name` or `name: ` when an argument is required.
    public var insertion: String {
        arity.lowerBound == 0 ? name : "\(name): "
    }

    public init(name: String, arity: ClosedRange<Int>, summary: String) {
        self.name = name
        self.arity = arity
        self.summary = summary
    }
}

public extension Template {
    /// Every filter, in `docs/guides/templates.md` §6 order.
    static let filterSignatures: [FilterSignature] = [
        FilterSignature(name: "default", arity: 1 ... 1, summary: "null, \"\", [] and {} become the argument"),
        FilterSignature(name: "round", arity: 0 ... 1, summary: "number to number, half away from zero"),
        FilterSignature(
            name: "format_date",
            arity: 0 ... 1,
            summary: "ISO-8601 string or Unix seconds to text; no pattern = local month, day and time"
        ),
        FilterSignature(name: "to_number", arity: 0 ... 0, summary: "number, numeric string or boolean to number"),
        FilterSignature(name: "to_string", arity: 0 ... 0, summary: "anything to text"),
        FilterSignature(name: "upper", arity: 0 ... 0, summary: "string to upper case"),
        FilterSignature(name: "lower", arity: 0 ... 0, summary: "string to lower case"),
        FilterSignature(name: "trim", arity: 0 ... 0, summary: "string without outer whitespace"),
        FilterSignature(name: "json", arity: 0 ... 0, summary: "any value to compact JSON text"),
        FilterSignature(name: "parse_json", arity: 0 ... 0, summary: "JSON text to a value"),
        FilterSignature(name: "count", arity: 0 ... 0, summary: "array or object size, string length"),
        FilterSignature(name: "first", arity: 0 ... 0, summary: "first element, null if empty"),
        FilterSignature(name: "last", arity: 0 ... 0, summary: "last element, null if empty"),
        FilterSignature(name: "join", arity: 1 ... 1, summary: "array of scalars to text"),
        FilterSignature(name: "map", arity: 1 ... 1, summary: "array to array of an expression over item"),
        FilterSignature(name: "filter", arity: 1 ... 1, summary: "array to the elements where an expression is truthy"),
        FilterSignature(name: "sum", arity: 0 ... 0, summary: "array of numbers to total, 0 if empty"),
        FilterSignature(name: "avg", arity: 0 ... 0, summary: "array of numbers to mean, null if empty"),
        FilterSignature(name: "min", arity: 0 ... 0, summary: "array of numbers to smallest, null if empty"),
        FilterSignature(name: "max", arity: 0 ... 0, summary: "array of numbers to largest, null if empty"),
        FilterSignature(name: "keys", arity: 0 ... 0, summary: "object to array of keys, sorted"),
        FilterSignature(name: "values", arity: 0 ... 0, summary: "object to array of values, in key order"),
    ]
}
