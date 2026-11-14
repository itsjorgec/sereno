// TimeRange — the dashboard time range as the app uses it (D-119, ADR 0031 §3 wave 2): the picker's titles, the
// instants a preset or custom range covers at a given moment, the `:bucket_seconds` rule and the panel parameters
// built from them, and the "No time range" footer rule. Pure and UIKit-free; the stored shape is FlowFormat's
// `DashboardTimeRange`.

import FlowFormat
import FlowStore
import Foundation

public extension DashboardTimeRange {
    /// The picker's title: "Last 15 min" … "Last 90d", or the two ends of a custom range.
    func title(locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        switch self {
        case let .preset(preset):
            preset.title
        case let .custom(from, to):
            DashboardTimeRange.customTitle(from: from, to: to, locale: locale, timeZone: timeZone)
        }
    }

    /// `from` and `to` at `now`: a preset ends now and reaches back its span, so "Last 24h" moves; Custom is fixed.
    func interval(now: Date) -> (from: Date, to: Date) {
        switch self {
        case let .preset(preset): (now.addingTimeInterval(-preset.seconds), now)
        case let .custom(from, to): (from, to)
        }
    }

    /// The values bound into a panel's `:from`, `:to` and `:bucket_seconds` at `now`.
    func parameters(now: Date) -> PanelQueryParameters {
        let (from, to) = interval(now: now)
        return PanelQueryParameters(
            from: from, to: to, bucketSeconds: TimeBucket.seconds(forSpan: to.timeIntervalSince(from))
        )
    }

    /// "Sep 30, 2026, 6:04 PM – Sep 30, 2026, 7:04 PM" in the Mac's locale and zone.
    static func customTitle(from: Date, to: Date, locale: Locale, timeZone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        style.timeZone = timeZone
        return "\(from.formatted(style)) – \(to.formatted(style))"
    }
}

public extension DashboardTimeRange.Preset {
    /// The picker row and the toolbar button (D-119; minutes keep the space, hours and days lose it, 2026-11-14).
    var title: String {
        switch self {
        case .last15Minutes: "Last 15 min"
        case .last30Minutes: "Last 30 min"
        case .lastHour: "Last 1h"
        case .last24Hours: "Last 24h"
        case .last7Days: "Last 7d"
        case .last30Days: "Last 30d"
        case .last60Days: "Last 60d"
        case .last90Days: "Last 90d"
        }
    }
}

/// `:bucket_seconds` from the range's span, so every preset draws at most 500 points a series (D-119): up to 1 h →
/// 60, 24 h → 300, 7 d → 1800, 30 d → 7200, 90 d → 21600, longer → 86400. Each limit belongs to the smaller bucket.
public enum TimeBucket {
    static let steps: [(span: TimeInterval, seconds: Int)] = [
        (3600, 60), (86400, 300), (7 * 86400, 1800), (30 * 86400, 7200), (90 * 86400, 21600),
    ]
    static let longest = 86400

    public static func seconds(forSpan span: TimeInterval) -> Int {
        steps.first { span <= $0.span }?.seconds ?? longest
    }
}

/// The footer marker of D-119 / D-70: a panel whose prepared statement names neither `:from` nor `:to` does not
/// follow the picker, and says so.
public enum TimeRangeMarker {
    public static let text = "No time range"

    /// Shown only over a result that ran: before a run, or after a failure, nothing is known.
    public static func shows(for result: QueryResult?) -> Bool {
        result.map { !$0.usesTimeRange } ?? false
    }
}
