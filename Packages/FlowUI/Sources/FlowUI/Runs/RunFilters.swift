// RunFilters — the runs list's filters (DESIGN §9, PRD §11.8, D-25): status chips (multi-select), date
// (Today / 7 days / All, default All) and action type (types that executed in the run).

import FlowEngine
import Foundation

/// The date filter (DESIGN §9).
public enum RunDateFilter: String, CaseIterable, Sendable, Hashable {
    case all
    case today
    case sevenDays

    public var title: String {
        switch self {
        case .all: "All dates"
        case .today: "Today"
        case .sevenDays: "Last 7 days"
        }
    }

    /// The earliest start time the filter keeps; `nil` keeps everything.
    public func cutoff(now: Date, calendar: Calendar) -> Date? {
        switch self {
        case .all: nil
        case .today: calendar.startOfDay(for: now)
        case .sevenDays: now.addingTimeInterval(-7 * 24 * 60 * 60)
        }
    }
}

public struct RunFilters: Sendable, Hashable {
    /// The status chips that are on; all four by default. An empty set shows nothing.
    public var statuses: Set<RunStatus> = Set(RunStatus.allCases)
    public var date: RunDateFilter = .all
    /// Only runs in which an action of this type executed (D-25); `nil` for every type.
    public var actionType: ActionType?

    public init(
        statuses: Set<RunStatus> = Set(RunStatus.allCases),
        date: RunDateFilter = .all,
        actionType: ActionType? = nil
    ) {
        self.statuses = statuses
        self.date = date
        self.actionType = actionType
    }

    /// No filter narrows the list ("No runs yet" rather than "No runs match these filters").
    public var isDefault: Bool {
        self == RunFilters()
    }

    /// The status to push down to `RunRepository.runs(status:)`: only when exactly one chip is on (the store
    /// filters one status; several are filtered here).
    public var storeStatus: RunStatus? {
        statuses.count == 1 ? statuses.first : nil
    }

    public mutating func toggle(_ status: RunStatus) {
        if statuses.contains(status) {
            statuses.remove(status)
        } else {
            statuses.insert(status)
        }
    }

    /// Whether `row` passes every filter.
    public func matches(_ row: RunRow, now: Date, calendar: Calendar) -> Bool {
        guard statuses.contains(row.run.status) else { return false }
        if let cutoff = date.cutoff(now: now, calendar: calendar), row.run.startedAt < cutoff {
            return false
        }
        if let actionType, !row.actionTypes.contains(actionType) {
            return false
        }
        return true
    }
}

/// Paging over `RunRepository.runs(before:)`, which pages by `started_at` alone (PLAN slice-3 open item: two
/// runs in the same millisecond could be skipped). The next page is asked for with the cursor one
/// millisecond later, so runs sharing the last row's millisecond come back again and are de-duplicated by id;
/// when a full page is nothing but repeats, the strict cursor moves past that millisecond.
public enum RunPaging {
    public static let pageSize = 50
    /// The store keeps millisecond precision (`StoreTimestamp`).
    static let tieWindow: TimeInterval = 0.001

    /// The `before:` for the page after `last` (`nil` for the first page).
    public static func cursor(after last: Run?, strict: Bool) -> Date? {
        guard let last else { return nil }
        return strict ? last.startedAt : last.startedAt.addingTimeInterval(tieWindow)
    }

    /// `page` without the runs already listed.
    public static func newRuns(_ page: [Run], excluding known: Set<RunID>) -> [Run] {
        var seen = known
        return page.filter { seen.insert($0.id).inserted }
    }

    /// Whether another page may hold more rows: the page was full and it has not crossed the date cutoff.
    public static func hasMore(page: [Run], limit: Int, cutoff: Date?) -> Bool {
        guard page.count >= limit, let last = page.last else { return false }
        if let cutoff, last.startedAt < cutoff {
            return false
        }
        return true
    }
}
