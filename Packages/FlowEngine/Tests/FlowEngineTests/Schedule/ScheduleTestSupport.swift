@testable import FlowEngine
import Foundation

/// Shared helpers for the scheduler suites (ADR 0024).
enum ScheduleFixture {
    static let chicago = zone("America/Chicago")
    static let utc = zone("UTC")

    static func zone(_ identifier: String) -> TimeZone {
        TimeZone(identifier: identifier) ?? .gmt
    }

    /// Parses an ISO-8601 instant such as `2026-09-30T07:00:00-05:00`; traps on a typo in a test literal.
    static func date(_ text: String) -> Date {
        do {
            return try Date.ISO8601FormatStyle().parse(text)
        } catch {
            preconditionFailure("Bad test date \(text): \(error)")
        }
    }

    /// Formats `date` as ISO-8601 in `zone`, for readable expectations.
    static func iso(_ date: Date?, _ zone: TimeZone = chicago) -> String? {
        date?.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone))
    }

    static func cron(_ text: String) -> CronExpression? {
        try? CronExpression(parsing: text)
    }

    /// The first `count` occurrences of `text` after `start`, as ISO strings in `zone`.
    static func occurrences(_ text: String, after start: String, count: Int, in zone: TimeZone = chicago)
        -> [String]
    {
        guard let expression = cron(text) else { return [] }
        var results: [String] = []
        var cursor = date(start)
        for _ in 0 ..< count {
            guard let next = expression.nextOccurrence(after: cursor, in: zone) else { break }
            results.append(iso(next, zone) ?? "")
            cursor = next
        }
        return results
    }
}
