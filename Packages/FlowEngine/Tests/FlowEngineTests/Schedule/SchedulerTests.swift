@testable import FlowEngine
import Foundation
import Testing

/// Every test drives time through `ManualClock`; nothing sleeps on the wall clock (ADR 0024).
@Suite("Scheduler")
struct SchedulerTests {
    typealias Fix = ScheduleFixture

    static let chicagoLocation = ScheduleLocation(latitude: 41.8781, longitude: -87.6298)

    struct Harness {
        let scheduler: Scheduler
        let clock: ManualClock
        let recorder: FireRecorder
        let flowID = FlowID()

        init(now: String, location: ScheduleLocation? = nil) {
            let clock = ManualClock(now: Fix.date(now))
            let recorder = FireRecorder()
            self.clock = clock
            self.recorder = recorder
            scheduler = Scheduler(clock: clock, location: FixedScheduleLocation(location)) { fire in
                await recorder.record(fire)
            }
        }

        @discardableResult
        func register(
            _ config: [String: JSONValue],
            slug: Slug = "tick",
            enabledAt: String? = nil,
            lastFiredAt: String? = nil,
            id: ActionID = ActionID()
        ) async throws -> ActionID {
            var enabled = await clock.now
            if let enabledAt {
                enabled = Fix.date(enabledAt)
            }
            try await scheduler.register(
                flowID: flowID, actionID: id, slug: slug, config: config,
                enabledAt: enabled, lastFiredAt: lastFiredAt.map(Fix.date)
            )
            return id
        }

        func advance(to text: String) async {
            await clock.advance(to: Fix.date(text))
        }

        func idle(until text: String) async {
            await waitForSleeper(on: clock, deadline: Fix.date(text))
        }

        var fires: [ScheduleFire] {
            get async { await recorder.fires }
        }
    }

    static func daily(_ time: String, _ extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        extra.merging(["mode": "daily_at", "expression": .string(time), "timezone": "America/Chicago"]) { $1 }
    }

    // MARK: - On-time fires

    @Test("daily_at fires at its time and emits scheduled_for, fired_at and mode in the zone")
    func dailyFires() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        let id = try await harness.register(Self.daily("07:00"))
        await harness.scheduler.start()
        await harness.idle(until: "2026-09-30T07:00:00-05:00")
        await harness.advance(to: "2026-09-30T07:00:00-05:00")
        await harness.recorder.waitFor(count: 1)
        await harness.idle(until: "2026-10-01T07:00:00-05:00")
        let fires = await harness.fires
        #expect(fires.count == 1)
        #expect(fires.first?.actionID == id)
        #expect(fires.first?.flowID == harness.flowID)
        #expect(fires.first?.slug == "tick")
        #expect(fires.first?.event == [
            "scheduled_for": "2026-09-30T07:00:00-05:00",
            "fired_at": "2026-09-30T07:00:00-05:00",
            "mode": "daily_at",
        ])
        #expect(await harness.scheduler.nextOccurrence(for: id) == Fix.date("2026-10-01T07:00:00-05:00"))
        await harness.scheduler.stop()
    }

    @Test("A fire observed within the late tolerance still fires, stamped with both instants")
    func slightlyLate() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        try await harness.register(Self.daily("07:00"))
        await harness.scheduler.start()
        await harness.idle(until: "2026-09-30T07:00:00-05:00")
        await harness.advance(to: "2026-09-30T07:00:45-05:00")
        await harness.recorder.waitFor(count: 1)
        let fire = try #require(await harness.fires.first)
        #expect(fire.scheduledFor == Fix.date("2026-09-30T07:00:00-05:00"))
        #expect(fire.firedAt == Fix.date("2026-09-30T07:00:45-05:00"))
        await harness.scheduler.stop()
    }

    @Test("interval is phase-locked to the enable time")
    func intervalPhaseLock() async throws {
        let harness = Harness(now: "2026-09-30T06:00:07-05:00")
        let id = try await harness.register(["mode": "interval", "expression": "5m", "timezone": "America/Chicago"])
        #expect(await harness.scheduler.nextOccurrence(for: id) == Fix.date("2026-09-30T06:05:07-05:00"))
        await harness.scheduler.start()
        await harness.idle(until: "2026-09-30T06:05:07-05:00")
        await harness.advance(to: "2026-09-30T06:05:07-05:00")
        await harness.recorder.waitFor(count: 1)
        await harness.idle(until: "2026-09-30T06:10:07-05:00")
        await harness.advance(to: "2026-09-30T06:10:07-05:00")
        await harness.recorder.waitFor(count: 2)
        await harness.idle(until: "2026-09-30T06:15:07-05:00")
        #expect(await harness.fires.map(\.scheduledFor) == [
            Fix.date("2026-09-30T06:05:07-05:00"), Fix.date("2026-09-30T06:10:07-05:00"),
        ])
        await harness.scheduler.stop()
        // An earlier enable time keeps its own phase; a number is seconds.
        let other = Harness(now: "2026-09-30T06:05:00-05:00")
        let early = try await other.register(
            ["mode": "interval", "expression": 300], enabledAt: "2026-09-30T05:52:30-05:00"
        )
        #expect(await other.scheduler.nextOccurrence(for: early) == Fix.date("2026-09-30T05:57:30-05:00"))
        await other.scheduler.wake()
        #expect(await other.scheduler.nextOccurrence(for: early) == Fix.date("2026-09-30T05:57:30-05:00"))
    }

    @Test("days_of_week filters daily_at, cron and interval occurrences in the schedule's zone")
    func daysOfWeek() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00") // a Wednesday
        let weekend = try await harness.register(Self.daily("07:00", ["days_of_week": ["Sat", "sun"]]))
        #expect(await harness.scheduler.nextOccurrence(for: weekend) == Fix.date("2026-10-03T07:00:00-05:00"))
        let hourly = try await harness.register([
            "mode": "cron", "expression": "0 * * * *", "timezone": "America/Chicago", "days_of_week": [1],
        ])
        #expect(await harness.scheduler.nextOccurrence(for: hourly) == Fix.date("2026-10-05T00:00:00-05:00"))
        let interval = try await harness.register([
            "mode": "interval", "expression": "1h", "timezone": "America/Chicago", "days_of_week": ["friday"],
        ])
        #expect(await harness.scheduler.nextOccurrence(for: interval) == Fix.date("2026-10-02T00:00:00-05:00"))
    }

    @Test("Solar schedules need a location and apply offset_minutes")
    func solar() async throws {
        let located = Harness(now: "2026-09-30T06:00:00-05:00", location: Self.chicagoLocation)
        let id = try await located.register([
            "mode": "sunset", "offset_minutes": -30, "timezone": "America/Chicago",
        ])
        let next = try #require(await located.scheduler.nextOccurrence(for: id))
        let expected = Fix.date("2026-09-30T18:03:42-05:00")
        #expect(abs(next.timeIntervalSince(expected)) < 60)
        let sunrise = try await located.register(["mode": "sunrise", "timezone": "America/Chicago"])
        // Today's sunrise (06:46) is still ahead at 06:00.
        let rise = try #require(await located.scheduler.nextOccurrence(for: sunrise))
        #expect(CivilDateTime(rise, in: Fix.chicago).day == 30)

        let unlocated = Harness(now: "2026-09-30T06:00:00-05:00")
        await #expect(throws: ScheduleError(issues: [ConfigIssue(
            field: "mode", message: "Sunrise and sunset need a location; set it in Settings › General."
        )])) {
            try await unlocated.register(["mode": "sunrise"])
        }
    }

    @Test("A polar season skips days with no event")
    func polarSkip() async throws {
        let harness = Harness(
            now: "2026-06-21T12:00:00+02:00", location: ScheduleLocation(latitude: 69.65, longitude: 18.96)
        )
        let id = try await harness.register(["mode": "sunset", "timezone": "Europe/Oslo"])
        let next = try #require(await harness.scheduler.nextOccurrence(for: id))
        let civil = CivilDateTime(next, in: Fix.zone("Europe/Oslo"))
        #expect(civil.month == 7 && civil.day > 15) // the midnight sun ends in late July
    }

    // MARK: - DST

    @Test("daily_at inside the spring-forward gap fires at the next valid instant")
    func springForward() async throws {
        let harness = Harness(now: "2027-03-13T12:00:00-06:00")
        let id = try await harness.register(Self.daily("02:30"))
        #expect(await harness.scheduler.nextOccurrence(for: id) == Fix.date("2027-03-14T03:00:00-05:00"))
        await harness.scheduler.start()
        await harness.idle(until: "2027-03-14T03:00:00-05:00")
        await harness.advance(to: "2027-03-14T03:00:00-05:00")
        await harness.recorder.waitFor(count: 1)
        await harness.idle(until: "2027-03-15T02:30:00-05:00")
        #expect(await harness.fires.count == 1)
        await harness.scheduler.stop()
    }

    @Test("daily_at inside the fall-back repeated hour fires once")
    func fallBack() async throws {
        let harness = Harness(now: "2026-10-31T12:00:00-05:00")
        let id = try await harness.register(Self.daily("01:30"))
        await harness.scheduler.start()
        await harness.idle(until: "2026-11-01T01:30:00-05:00")
        await harness.advance(to: "2026-11-01T01:30:00-05:00")
        await harness.recorder.waitFor(count: 1)
        await harness.idle(until: "2026-11-02T01:30:00-06:00")
        // The second 01:30 (CST) passes without a fire.
        await harness.advance(to: "2026-11-01T01:30:00-06:00")
        #expect(await harness.fires.count == 1)
        #expect(await harness.scheduler.nextOccurrence(for: id) == Fix.date("2026-11-02T01:30:00-06:00"))
        await harness.scheduler.stop()
    }

    // MARK: - Missed occurrences and catch-up

    @Test("Missed occurrences are not replayed by default")
    func noCatchUpByDefault() async throws {
        let harness = Harness(now: "2026-09-30T12:00:00-05:00")
        let id = try await harness.register(Self.daily("07:00"), enabledAt: "2026-09-28T06:00:00-05:00")
        await harness.scheduler.start()
        await harness.idle(until: "2026-10-01T07:00:00-05:00")
        #expect(await harness.fires.isEmpty)
        #expect(await harness.scheduler.nextOccurrence(for: id) == Fix.date("2026-10-01T07:00:00-05:00"))
        await harness.scheduler.stop()
    }

    @Test("catch_up replays exactly the most recent missed occurrence at start, with its original instant")
    func catchUpAtStart() async throws {
        let harness = Harness(now: "2026-09-30T12:00:00-05:00")
        try await harness.register(Self.daily("07:00", ["catch_up": true]), enabledAt: "2026-09-28T06:00:00-05:00")
        await harness.scheduler.start()
        await harness.recorder.waitFor(count: 1)
        await harness.idle(until: "2026-10-01T07:00:00-05:00")
        let fires = await harness.fires
        #expect(fires.count == 1)
        #expect(fires.first?.event == [
            "scheduled_for": "2026-09-30T07:00:00-05:00",
            "fired_at": "2026-09-30T12:00:00-05:00",
            "mode": "daily_at",
        ])
        await harness.scheduler.stop()
    }

    @Test("catch_up never replays an occurrence at or before the last fire")
    func catchUpBoundedByLastFire() async throws {
        let harness = Harness(now: "2026-09-30T12:00:00-05:00")
        try await harness.register(
            Self.daily("07:00", ["catch_up": true]),
            enabledAt: "2026-09-01T06:00:00-05:00",
            lastFiredAt: "2026-09-30T07:00:00-05:00"
        )
        await harness.scheduler.start()
        await harness.idle(until: "2026-10-01T07:00:00-05:00")
        #expect(await harness.fires.isEmpty)
        await harness.scheduler.stop()
    }

    @Test("After the Mac sleeps through occurrences, catch_up fires one and the default fires none")
    func sleepThrough() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        try await harness.register(Self.daily("07:00", ["catch_up": true]), slug: "catching")
        try await harness.register(Self.daily("07:00"), slug: "plain")
        await harness.scheduler.start()
        await harness.idle(until: "2026-09-30T07:00:00-05:00")
        // Asleep for two days: the loop's sleep ends long after its deadline.
        await harness.advance(to: "2026-10-02T09:00:00-05:00")
        await harness.recorder.waitFor(count: 1)
        await harness.scheduler.wake()
        await harness.idle(until: "2026-10-03T07:00:00-05:00")
        let fires = await harness.fires
        #expect(fires.map(\.slug) == ["catching"])
        #expect(fires.first?.scheduledFor == Fix.date("2026-10-02T07:00:00-05:00"))
        #expect(fires.first?.firedAt == Fix.date("2026-10-02T09:00:00-05:00"))
        await harness.scheduler.stop()
    }

    @Test("wake() after a clock change recomputes from the new time")
    func wakeAfterClockChange() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        let id = try await harness.register(Self.daily("07:00"))
        await harness.scheduler.start()
        await harness.idle(until: "2026-09-30T07:00:00-05:00")
        await harness.advance(to: "2026-09-29T06:00:00-05:00") // set back a day
        await harness.scheduler.wake()
        await harness.idle(until: "2026-09-29T07:00:00-05:00")
        #expect(await harness.scheduler.nextOccurrence(for: id) == Fix.date("2026-09-29T07:00:00-05:00"))
        await harness.advance(to: "2026-09-29T07:00:00-05:00")
        await harness.recorder.waitFor(count: 1)
        await harness.scheduler.stop()
    }

    @Test("wake() while stopped only recomputes and re-reads the location")
    func wakeWhileStopped() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        let id = try await harness.register(Self.daily("07:00", ["catch_up": true]))
        await harness.advance(to: "2026-09-30T08:00:00-05:00")
        await harness.scheduler.wake()
        #expect(await harness.scheduler.nextOccurrence(for: id) == Fix.date("2026-09-30T07:00:00-05:00"))
        #expect(await harness.fires.isEmpty)
    }

    // MARK: - Registration while running

    @Test("Registering while running reschedules the sleeping loop")
    func registerWhileRunning() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        await harness.scheduler.start()
        await waitForSleeper(on: harness.clock, deadline: .distantFuture)
        try await harness.register(Self.daily("07:00"))
        await harness.idle(until: "2026-09-30T07:00:00-05:00")
        await harness.advance(to: "2026-09-30T07:00:00-05:00")
        await harness.recorder.waitFor(count: 1)
        await harness.scheduler.stop()
    }

    @Test("Re-registering an action replaces its schedule")
    func reRegister() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        let id = try await harness.register(Self.daily("07:00"))
        try await harness.register(Self.daily("08:15"), id: id)
        #expect(await harness.scheduler.nextOccurrence(for: id) == Fix.date("2026-09-30T08:15:00-05:00"))
    }

    @Test("unregister stops a schedule from firing")
    func unregister() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        let id = try await harness.register(Self.daily("07:00"))
        await harness.scheduler.start()
        await harness.idle(until: "2026-09-30T07:00:00-05:00")
        await harness.scheduler.unregister(actionID: id)
        await waitForSleeper(on: harness.clock, deadline: .distantFuture)
        await harness.advance(to: "2026-09-30T07:00:00-05:00")
        #expect(await harness.scheduler.nextOccurrence(for: id) == nil)
        #expect(await harness.fires.isEmpty)
        await harness.scheduler.stop()
    }

    @Test("Two schedules due at the same instant both fire, in slug order")
    func simultaneous() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        try await harness.register(Self.daily("07:00"), slug: "zeta")
        try await harness.register(
            ["mode": "cron", "expression": "0 7 * * *", "timezone": "America/Chicago"],
            slug: "alpha"
        )
        await harness.scheduler.start()
        await harness.idle(until: "2026-09-30T07:00:00-05:00")
        await harness.advance(to: "2026-09-30T07:00:00-05:00")
        await harness.recorder.waitFor(count: 2)
        let fires = await harness.fires
        #expect(fires.map(\.slug) == ["alpha", "zeta"])
        #expect(fires.last?.event.objectValue?["mode"] == "daily_at")
        #expect(fires.first?.event.objectValue?["mode"] == "cron")
        await harness.scheduler.stop()
    }

    @Test("stop() cancels the sleep; a later start treats the gap as missed")
    func stopCancels() async throws {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        try await harness.register(Self.daily("07:00"))
        await harness.scheduler.start()
        await harness.scheduler.start() // idempotent
        await harness.idle(until: "2026-09-30T07:00:00-05:00")
        await harness.scheduler.stop()
        await waitUntil(
            "no sleeper left after stop()",
            describe: { await "sleepers: \(harness.clock.sleeperDeadlines)" },
            { await harness.clock.sleeperDeadlines.isEmpty }
        )
        await harness.advance(to: "2026-09-30T07:30:00-05:00")
        #expect(await harness.fires.isEmpty)
        await harness.scheduler.start()
        await harness.idle(until: "2026-10-01T07:00:00-05:00")
        #expect(await harness.fires.isEmpty)
        await harness.scheduler.stop()
    }

    // MARK: - Validation

    @Test("register rejects an invalid config with every issue")
    func invalidConfig() async {
        let harness = Harness(now: "2026-09-30T06:00:00-05:00")
        do {
            try await harness.register([
                "mode": "cron", "expression": "0 25 * * *", "timezone": "Mars/Base",
                "days_of_week": ["someday"], "catch_up": "yes",
            ])
            Issue.record("register should throw")
        } catch let error as ScheduleError {
            #expect(error.issues.map(\.field) == ["expression", "timezone", "days_of_week[0]", "catch_up"])
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}

/// Collects fires from a ``Scheduler`` handler and lets a test wait for a count (bounded by `testWaitLimit`).
actor FireRecorder {
    private(set) var fires: [ScheduleFire] = []

    func record(_ fire: ScheduleFire) {
        fires.append(fire)
    }

    @discardableResult
    func waitFor(count: Int, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
        await waitUntil(
            "\(count) schedule fire(s)",
            sourceLocation: sourceLocation,
            describe: { "fires so far: \(self.fires.map(\.slug.rawValue))" },
            { self.fires.count >= count }
        )
    }
}
