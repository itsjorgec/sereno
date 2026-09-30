// StoreTimestamp — the one text format every engine timestamp column holds (PRD §9.1; v001 conventions).
import Foundation

/// Converts between `Date` and the ISO-8601 text the engine tables store: UTC, millisecond precision,
/// `Z` suffix — `2026-09-30T18:04:05.250Z` (see the conventions at the top of `V001EngineTables.swift`).
///
/// The format sorts lexicographically in chronological order, so range filters and `ORDER BY` on these
/// columns compare text and still mean "earlier" and "later".
///
/// Precision is one millisecond, rounded to nearest. Both directions go through the same canonical value
/// (``normalized(_:)``: whole milliseconds divided by 1000), so `date(from: string(from: d))` equals
/// `normalized(d)` exactly — `ISO8601FormatStyle` alone truncates, which turns `.001` held as
/// `0.000999…` into `.000`.
public enum StoreTimestamp {
    /// Parses text with a fraction. `ISO8601FormatStyle` is a `Sendable` value, safe from every actor.
    static let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)

    /// Formats whole seconds, and parses rows written by hand (the `sqlite3` CLI, tests) without a fraction.
    static let wholeSecondStyle = Date.ISO8601FormatStyle(timeZone: .gmt)

    /// The stored text for `date`.
    public static func string(from date: Date) -> String {
        let milliseconds = Int64(milliseconds(date))
        let seconds = milliseconds >= 0 ? milliseconds / 1000 : (milliseconds - 999) / 1000
        let fraction = String(milliseconds - seconds * 1000)
        let whole = wholeSecondStyle.format(Date(timeIntervalSince1970: Double(seconds)))
        return whole.dropLast() + "." + String(repeating: "0", count: 3 - fraction.count) + fraction + "Z"
    }

    /// The date a stored text denotes, or `nil` when it is not ISO-8601.
    public static func date(from text: String) -> Date? {
        guard let parsed = (try? style.parse(text)) ?? (try? wholeSecondStyle.parse(text)) else { return nil }
        return normalized(parsed)
    }

    /// `date` with the precision the store keeps, i.e. exactly what a round trip through a column returns.
    public static func normalized(_ date: Date) -> Date {
        Date(timeIntervalSince1970: milliseconds(date) / 1000)
    }

    private static func milliseconds(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }
}
