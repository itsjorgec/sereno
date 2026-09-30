// Scheduler — the actor that fires Schedule triggers (PRD §5.3, §7.1 T2; ADR 0017, 0023 §5, 0024).
//
// One loop task per scheduler: it sleeps on the injected clock until the earliest next occurrence of any
// registered schedule, fires everything due, recomputes, and sleeps again. Registering, unregistering and
// `wake()` interrupt the sleep so the loop recomputes at once. The loop never observes the system; the app
// forwards wake and clock-change notifications to `wake()` (ADR 0024 "Clock injection").

import Foundation

/// Fires Schedule triggers through a handler closure (ADR 0024; the app wires the handler to
/// `RunCoordinator.start`, ADR 0023 §5).
///
/// **Missed occurrences** (ADR 0024): an occurrence fires on time when the loop observes it within
/// ``lateTolerance`` of its instant and after the scheduler last started or woke. Any other past occurrence was
/// missed — the app was not running or the Mac slept — and is dropped, unless the schedule has `catch_up: true`,
/// in which case only the most recent missed occurrence fires, once, with `scheduled_for` set to its original
/// instant.
public actor Scheduler {
    /// How late the loop may observe an occurrence and still fire it as on time.
    public static let lateTolerance: TimeInterval = 60

    private struct Entry {
        let flowID: FlowID
        let slug: Slug
        let spec: ScheduleSpec
        let enabledAt: Date
        /// Occurrences at or before this instant are accounted for: fired, or dropped as missed.
        var cursor: Date
        var next: Date?
    }

    private let clock: any SchedulerClock
    private let locationProvider: any ScheduleLocationProvider
    private let handler: @Sendable (ScheduleFire) async -> Void

    private var entries: [ActionID: Entry] = [:]
    private var location: ScheduleLocation?
    /// When the scheduler last started or woke; `nil` while stopped.
    private var watchingSince: Date?
    private var loopTask: Task<Void, Never>?
    private var sleepTask: Task<Void, any Error>?

    public init(
        clock: any SchedulerClock,
        location: any ScheduleLocationProvider,
        handler: @escaping @Sendable (ScheduleFire) async -> Void
    ) {
        self.clock = clock
        locationProvider = location
        self.handler = handler
    }

    // MARK: - Registration

    /// Validates and registers (or replaces) the Schedule trigger `actionID` (PRD §7.1 T2).
    ///
    /// `enabledAt` phase-locks an `interval` and, with `lastFiredAt`, bounds the missed occurrences a
    /// `catch_up` schedule may replay: occurrences at or before `max(enabledAt, lastFiredAt)` are never missed.
    /// Throws a ``ScheduleError`` whose issues become `invalid_config` (a bad mode, cron expression, interval
    /// under 5 s, `HH:mm`, time zone, day, or a solar mode with no location in Settings, ADR 0024).
    public func register(
        flowID: FlowID,
        actionID: ActionID,
        slug: Slug,
        config: [String: JSONValue],
        enabledAt: Date,
        lastFiredAt: Date? = nil
    ) async throws(ScheduleError) {
        let isSolar = config["mode"]?.stringValue.flatMap(ScheduleSpec.Mode.init(rawValue:))?.isSolar ?? false
        if isSolar {
            location = await locationProvider.location()
        }
        let spec = try ScheduleSpec.parse(config, hasLocation: !isSolar || location != nil)
        let cursor = max(enabledAt, lastFiredAt ?? enabledAt)
        entries[actionID] = Entry(
            flowID: flowID,
            slug: slug,
            spec: spec,
            enabledAt: enabledAt,
            cursor: cursor,
            next: spec.nextOccurrence(after: cursor, enabledAt: enabledAt, location: location)
        )
        interruptSleep()
    }

    /// Removes the Schedule trigger `actionID`; nothing further fires for it.
    public func unregister(actionID: ActionID) {
        entries[actionID] = nil
        interruptSleep()
    }

    /// The next instant `actionID` will fire at, for the inspector and for tests; `nil` when unregistered or
    /// when nothing is in reach.
    public func nextOccurrence(for actionID: ActionID) -> Date? {
        entries[actionID]?.next
    }

    // MARK: - Lifecycle

    /// Starts the loop (at launch). Occurrences since each schedule's enable or last fire are missed:
    /// a `catch_up` schedule replays the most recent one now (ADR 0024).
    public func start() async {
        guard loopTask == nil else { return }
        let now = await clock.now
        location = await locationProvider.location()
        guard loopTask == nil else { return }
        watchingSince = now
        recompute(now: now)
        loopTask = Task { await self.runLoop() }
    }

    /// Stops the loop and cancels its sleep; registrations are kept for a later `start()`.
    public func stop() {
        loopTask?.cancel()
        sleepTask?.cancel()
        loopTask = nil
        sleepTask = nil
        watchingSince = nil
    }

    /// The Mac woke, or the system clock or time zone changed (forwarded by the app, ADR 0024): re-reads the
    /// location, recomputes every schedule from the new time, and treats occurrences that passed meanwhile as
    /// missed (replaying one for `catch_up` schedules).
    public func wake() async {
        let now = await clock.now
        location = await locationProvider.location()
        recompute(now: now)
        if loopTask != nil {
            watchingSince = now
            interruptSleep()
        }
    }

    // MARK: - Loop

    private func runLoop() async {
        while !Task.isCancelled {
            await fireDue(now: clock.now)
            guard !Task.isCancelled else { return }
            let deadline = entries.values.compactMap(\.next).min() ?? .distantFuture
            let clock = clock
            let sleeper = Task { try await clock.sleep(until: deadline) }
            sleepTask = sleeper
            _ = try? await sleeper.value
        }
    }

    private func interruptSleep() {
        sleepTask?.cancel()
    }

    /// Re-derives every `next` after a wake or clock change; a clock set backwards rewinds the cursors.
    private func recompute(now: Date) {
        for (id, entry) in entries {
            var entry = entry
            entry.cursor = min(entry.cursor, now)
            entry.next = entry.spec.nextOccurrence(after: entry.cursor, enabledAt: entry.enabledAt, location: location)
            entries[id] = entry
        }
    }

    /// Fires every schedule that is due at `now` (at most once each), then hands the fires to the handler in
    /// instant order (slug order for a tie).
    private func fireDue(now: Date) async {
        var fires: [ScheduleFire] = []
        for (id, entry) in entries {
            guard let next = entry.next, next <= now else { continue }
            var updated = entry
            let latest = entry.spec.latestOccurrence(
                after: entry.cursor, through: now, enabledAt: entry.enabledAt, location: location
            ) ?? next
            let onTime = now.timeIntervalSince(latest) <= Self.lateTolerance && latest >= (watchingSince ?? now)
            if onTime || entry.spec.catchUp {
                fires.append(fire(id, entry, scheduledFor: latest, firedAt: now))
            }
            updated.cursor = now
            updated.next = entry.spec.nextOccurrence(after: now, enabledAt: entry.enabledAt, location: location)
            entries[id] = updated
        }
        fires.sort { ($0.scheduledFor, $0.slug) < ($1.scheduledFor, $1.slug) }
        for item in fires {
            await handler(item)
        }
    }

    private func fire(_ id: ActionID, _ entry: Entry, scheduledFor: Date, firedAt: Date) -> ScheduleFire {
        ScheduleFire(
            flowID: entry.flowID,
            actionID: id,
            slug: entry.slug,
            scheduledFor: scheduledFor,
            firedAt: firedAt,
            event: ScheduleFire.event(
                scheduledFor: scheduledFor,
                firedAt: firedAt,
                mode: entry.spec.mode.rawValue,
                timeZone: entry.spec.timeZone
            )
        )
    }
}
