// HomeSchedulers — one `Scheduler` per home, so a solar schedule uses its Flow's home's location (ADR 0041 open
// question 1; ADR 0024). FlowEngine's `Scheduler` holds one location for all its entries, so the runtime keeps one
// scheduler per home (`nil` = Flows without a home, which use Settings › General) behind the same calls.

import FlowEngine
import FlowStore
import Foundation

/// The location a solar schedule of a Flow in `home` uses: the home's own (Settings › General per home), else the
/// Settings › General one (`HomeRepository.effectiveLocation(of:)`); a read error counts as "no location".
struct HomeLocationProvider: ScheduleLocationProvider {
    let database: AppDatabase
    let home: HomeID?

    func location() async -> ScheduleLocation? {
        guard let value = try? await HomeRepository(database: database).effectiveLocation(of: home) else { return nil }
        return ScheduleLocation(latitude: value.latitude, longitude: value.longitude)
    }
}

/// Schedule triggers routed to one ``Scheduler`` per home. Same calls as `Scheduler`, plus the Flow's home on
/// `register`; a trigger registered again under another home moves to that home's scheduler.
actor HomeSchedulers {
    private let clock: any SchedulerClock
    private let database: AppDatabase
    private let handler: @Sendable (ScheduleFire) async -> Void
    private var schedulers: [HomeID?: Scheduler] = [:]
    private var owners: [ActionID: HomeID?] = [:]
    private var started = false

    init(clock: any SchedulerClock, database: AppDatabase, handler: @escaping @Sendable (ScheduleFire) async -> Void) {
        self.clock = clock
        self.database = database
        self.handler = handler
    }

    /// `Scheduler.register` of the Schedule trigger `action` on the scheduler of `flow`'s home (created, and
    /// started when the others are, on first use).
    func register(
        _ action: Action, of flow: Flow, enabledAt: Date, lastFiredAt: Date? = nil
    ) async throws(ScheduleError) {
        let home = flow.homeID
        if let previous = owners[action.id], previous != home {
            await schedulers[previous]?.unregister(actionID: action.id)
            owners[action.id] = nil
        }
        let scheduler = await scheduler(for: home)
        try await scheduler.register(
            flowID: flow.id, actionID: action.id, slug: action.slug, config: action.config, enabledAt: enabledAt,
            lastFiredAt: lastFiredAt
        )
        owners[action.id] = .some(home)
    }

    func unregister(actionID: ActionID) async {
        guard let home = owners.removeValue(forKey: actionID) else { return }
        await schedulers[home]?.unregister(actionID: actionID)
    }

    func nextOccurrence(for actionID: ActionID) async -> Date? {
        guard let home = owners[actionID] else { return nil }
        return await schedulers[home]?.nextOccurrence(for: actionID)
    }

    func start() async {
        started = true
        for scheduler in schedulers.values {
            await scheduler.start()
        }
    }

    func stop() async {
        started = false
        for scheduler in schedulers.values {
            await scheduler.stop()
        }
    }

    /// Every home's scheduler re-reads its location and recomputes (ADR 0024).
    func wake() async {
        for scheduler in schedulers.values {
            await scheduler.wake()
        }
    }

    private func scheduler(for home: HomeID?) async -> Scheduler {
        if let existing = schedulers[home] {
            return existing
        }
        let scheduler = Scheduler(
            clock: clock, location: HomeLocationProvider(database: database, home: home), handler: handler
        )
        schedulers[home] = scheduler
        if started {
            await scheduler.start()
        }
        return scheduler
    }
}
