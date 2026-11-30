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
        case .running, .waiting: dot = .running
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

    // MARK: - A Flow's slug follows its name (D-128)

    /// The name a Flow's slug derives from: the display name, or "Untitled Flow" while it is blank, as the sidebar
    /// shows it. A blank name mid-edit therefore moves the slug to `untitled_flow` and back, never to `action`.
    public static func effectiveName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Flow" : name
    }

    /// Whether `slug` is still the one `name` derives to, or a uniqued variant of it (`name`, `name_2`, …): never
    /// hand-set. The rule actions use (`EditorDocument.slugFollowsName`), applied to a Flow.
    public static func slugFollowsName(slug: Slug, name: String) -> Bool {
        let derived = Slug.derive(from: effectiveName(name)).rawValue
        let text = slug.rawValue
        guard text != derived else { return true }
        guard text.hasPrefix(derived + "_") else { return false }
        let suffix = text.dropFirst(derived.count + 1)
        return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
    }

    /// Why a Flow's slug may not move on rename.
    public enum SlugHold: Sendable, Hashable {
        /// A Send to Flow action (in the named Flow) targets the slug.
        case referenced(by: String)
        /// A Webhook trigger with no named secret keeps its generated secret under `webhook.<slug>.<trigger>`
        /// (ADR 0026 §5); a new slug would make a new secret and break every caller.
        case webhookSecret
    }

    /// What holds `flow`'s slug in place, `nil` when nothing does. `others` are the other Flows; the Flow's own
    /// actions count too (a Flow may send to itself).
    public static func slugHold(of flow: Flow, among others: [Flow]) -> SlugHold? {
        func targets(_ candidate: Flow) -> Bool {
            candidate.actions.contains {
                $0.type == .sendToFlow && $0.config["target_flow"]?.stringValue == flow.slug.rawValue
            }
        }
        if let referrer = others.first(where: { $0.id != flow.id && targets($0) }) {
            return .referenced(by: referrer.name)
        }
        if targets(flow) {
            return .referenced(by: flow.name)
        }
        let namesSecret = { (action: Action) in !(action.config["secret"]?.stringValue ?? "").isEmpty }
        if flow.actions.contains(where: { $0.type == .webhook && !namesSecret($0) }) {
            return .webhookSecret
        }
        return nil
    }

    /// The Flow as it is once renamed to `name`: the slug follows when it was auto-derived from the old name and
    /// nothing holds it (``slugHold(of:among:)``); otherwise only the name changes.
    public static func renamed(_ flow: Flow, to name: String, among others: [Flow]) -> Flow {
        var next = flow
        next.name = name
        guard slugFollowsName(slug: flow.slug, name: flow.name), slugHold(of: flow, among: others) == nil else {
            return next
        }
        let taken = others.filter { $0.id != flow.id }.map(\.slug)
        next.slug = Slug.derive(from: effectiveName(name)).uniqued(against: taken)
        return next
    }

    /// The note the Flow settings page shows under the slug when the slug does not match the name because
    /// something holds it; `nil` when the slug follows the name or nothing holds it.
    public static func slugNote(for flow: Flow, among others: [Flow]) -> String? {
        guard !slugFollowsName(slug: flow.slug, name: flow.name) else { return nil }
        switch slugHold(of: flow, among: others) {
        case let .referenced(name)?: return "Slug kept: referenced by \(name)"
        case .webhookSecret?: return "Slug kept: a webhook secret is named after it"
        case nil: return nil
        }
    }

    /// Whether `flow` is one the one-time repair re-derives: its slug is `untitled_flow` (or `untitled_flow_N`) but
    /// its name is something else.
    public static func needsSlugRepair(_ flow: Flow) -> Bool {
        slugFollowsName(slug: flow.slug, name: "Untitled Flow") && !slugFollowsName(slug: flow.slug, name: flow.name)
    }

    /// The Flows the one-time repair changes, as repaired: each is renamed from "Untitled Flow" to its own name under
    /// the rename rule, so a referenced slug stays. Each repaired slug is unique among every other Flow, including
    /// the ones repaired before it.
    public static func repairedFlows(_ flows: [Flow]) -> [Flow] {
        var current = flows
        var repaired: [Flow] = []
        for index in current.indices where needsSlugRepair(current[index]) {
            let flow = current[index]
            var old = flow
            old.name = "Untitled Flow"
            let fixed = renamed(old, to: flow.name, among: current.filter { $0.id != flow.id })
            guard fixed.slug != flow.slug else { continue }
            current[index] = fixed
            repaired.append(fixed)
        }
        return repaired
    }
}
