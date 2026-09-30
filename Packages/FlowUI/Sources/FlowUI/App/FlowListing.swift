// FlowListing — the sidebar Flows list: sort, search, tag filter, status dots and relative times (DESIGN §10,
// `mockups/04-flows-list-and-devices.html` `filteredSortedFlows` / `flowStatusText` / `timeAgo`).

import FlowEngine
import Foundation

/// The sidebar sort menu (DESIGN §10: name · updated · last run; default name).
public enum FlowSort: String, CaseIterable, Sendable, Hashable {
    case name
    case updated
    case lastRun = "last_run"

    public var label: String {
        switch self {
        case .name: "Name"
        case .updated: "Updated"
        case .lastRun: "Last run"
        }
    }
}

/// A Flow's last run as its sidebar dot shows it (DESIGN §10: ok / error / running / never; aborted in mockup 04).
public struct FlowRunSummary: Sendable, Hashable {
    public enum Dot: Sendable, Hashable {
        case never
        case running
        case succeeded
        case failed
        case aborted
    }

    public var dot: Dot
    /// When the run started (running) or finished.
    public var at: Date?

    public init(dot: Dot, at: Date? = nil) {
        self.dot = dot
        self.at = at
    }

    public static let never = FlowRunSummary(dot: .never)

    /// The summary of `run` (`finishedAt` once it ended, else `startedAt`).
    public init(run: Run) {
        switch run.status {
        case .running: dot = .running
        case .succeeded: dot = .succeeded
        case .failed: dot = .failed
        case .aborted: dot = .aborted
        }
        at = run.finishedAt ?? run.startedAt
    }
}

/// Pure list logic for the sidebar.
public enum FlowListing {
    /// The Flows the list shows: matching `search` (name, slug or a tag, case-insensitive) and `tag` when set,
    /// ordered by `sort` (ties by name, then slug).
    public static func visible(
        _ flows: [Flow],
        search: String,
        tag: String? = nil,
        sort: FlowSort,
        runs: [FlowID: FlowRunSummary]
    ) -> [Flow] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = flows.filter { flow in
            if let tag, !flow.tags.contains(tag) {
                return false
            }
            guard !query.isEmpty else { return true }
            return flow.name.lowercased().contains(query)
                || flow.slug.rawValue.contains(query)
                || flow.tags.contains { $0.lowercased().contains(query) }
        }
        return filtered.sorted { lhs, rhs in
            switch sort {
            case .name:
                break
            case .updated:
                let left = lhs.updatedAt ?? .distantPast
                let right = rhs.updatedAt ?? .distantPast
                if left != right {
                    return left > right
                }
            case .lastRun:
                let left = runs[lhs.id]?.at
                let right = runs[rhs.id]?.at
                if left != right {
                    guard let left else { return false }
                    guard let right else { return true }
                    return left > right
                }
            }
            return byName(lhs, rhs)
        }
    }

    private static func byName(_ lhs: Flow, _ rhs: Flow) -> Bool {
        let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        return order == .orderedSame ? lhs.slug < rhs.slug : order == .orderedAscending
    }

    /// Every tag in use, sorted.
    public static func tags(of flows: [Flow]) -> [String] {
        Array(Set(flows.flatMap(\.tags))).sorted()
    }

    /// The right-hand text of a row: "Never run", "Running…" or a relative time.
    public static func statusText(_ summary: FlowRunSummary?, now: Date) -> String {
        guard let summary, summary.dot != .never else { return "Never run" }
        if summary.dot == .running {
            return "Running…"
        }
        return summary.at.map { relativeTime($0, now: now) } ?? "—"
    }

    /// `mockups/04` `timeAgo`: just now · N min ago · N hr ago · N d ago · a short date.
    public static func relativeTime(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 45 {
            return "just now"
        }
        let minutes = seconds / 60
        if minutes < 90 {
            return "\(Int(minutes.rounded())) min ago"
        }
        let hours = minutes / 60
        if hours < 36 {
            return "\(Int(hours.rounded())) hr ago"
        }
        let days = hours / 24
        if days < 14 {
            return "\(Int(days.rounded())) d ago"
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// A slug for a new or duplicated Flow: derived from `name` (or `base`), unique among `flows`.
    public static func uniqueSlug(for name: String, base: Slug? = nil, among flows: [Flow]) -> Slug {
        (base ?? Slug.derive(from: name)).uniqued(against: flows.map(\.slug))
    }
}
