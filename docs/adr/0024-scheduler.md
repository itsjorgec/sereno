# 0024. Scheduler: cron grammar, solar events, catch-up and clocks

- Status: Accepted
- Date: 2026-09-30
- Deciders: Jorge (location source, 2026-09-30); orchestrator (Claude Fable 5.1)
- PRD: §5.2, §5.3, §7.1 T2; ADR 0017, 0023

## Context

PRD §7.1 T2 lists five schedule modes (`cron`, `interval`, `daily_at`, `sunrise`, `sunset`), a time zone, a
`days_of_week` filter and a `catch_up` option capped at one replay, but not the cron dialect, what the solar
modes need, how a sleeping Mac is treated, or how any of it is tested without waiting for wall-clock time.

## Decision

- **Cron** is the five-field POSIX dialect (`minute hour day-of-month month day-of-week`): `*`, lists `1,15`,
  ranges `1-5`, steps `*/15` and `1-30/5`, month and day names (`jan`, `mon`), `0` and `7` both Sunday;
  day-of-month and day-of-week combine with OR when both are restricted (Vixie cron); no seconds field, no
  `L`/`W`/`#`, no `@` macros. Hand-written parser in `FlowEngine/Schedule`, 100% covered like the template
  parser (same gate, `Sources/FlowEngine/Schedule/Cron*.swift`).
- **`interval`** is a duration in the Delay grammar (`30s`, `5m`, `2h`, or seconds), minimum 5 s, phase-locked
  to the trigger's enable time. **`daily_at`** is `HH:mm` in the schedule's time zone.
- **`sunrise` / `sunset`** are computed by the NOAA solar-position algorithm (`SolarCalculator`, pure
  function of date, latitude, longitude; accuracy about one minute) with `offset_minutes` applied. The
  coordinates come from the settings rows `location.latitude` / `location.longitude`, which Settings ›
  General prefills from the Mac's time zone (approximate, labelled) and lets the user correct by hand or with
  a "Use my location" button backed by CoreLocation in FlowUI (Jorge, 2026-09-30; PRD §7.1 T2 edited). A
  solar schedule with no coordinates is an `invalid_config` error at validation time, not a silent no-op.
  Polar days with no sunrise or sunset skip that day.
- **Time zone**: the config's `timezone` (IANA id) or the system zone; `days_of_week` filters occurrences
  in that zone. DST transitions are handled by computing occurrences in civil time and mapping each to an
  instant; a `daily_at` inside a skipped hour fires at the next valid instant, one inside a repeated hour
  fires once.
- **Missed occurrences**: an occurrence whose instant passed while the app was not running, or while the Mac
  slept, is missed. With `catch_up: false` (default) nothing is replayed; with `catch_up: true` the single
  most recent missed occurrence fires once at launch/wake, with `scheduled_for` set to its original instant.
- **Clock injection**: the `Scheduler` actor depends on a `SchedulerClock` (`now: Date`, `sleep(until:)`),
  with a `SystemClock` in production and a `ManualClock` in tests that advances on demand, so every rule
  above is tested without waiting. The scheduler recomputes the next occurrence of every enabled schedule
  after each fire and after every wake or clock change notification it is handed (the app forwards
  `NSWorkspace.didWakeNotification` and `NSSystemClockDidChange`; the engine never observes them itself).
- **Emitted event**: `{ "scheduled_for", "fired_at", "mode" }` (ISO-8601 in the schedule's zone) handed to
  `RunCoordinator.start` (ADR 0023 §5).

## Consequences

### Positive
- Deterministic and fully testable; no wall-clock sleeps in the test suite.
- The location decision keeps CoreLocation out of the engine and out of the first-launch path.

### Negative / risks
- Vixie's day-of-month/day-of-week OR rule surprises some users; documented in the schedule field's help.
- Solar accuracy depends on the coordinates; the time-zone prefill can be 30 minutes off at a zone's edge,
  hence the label and the correction paths.

## Alternatives considered

- **Quartz cron (seconds field, `L`/`W`/`#`)** — rejected: more grammar for no MVP need.
- **CoreLocation in the engine** — rejected: framework import, permission prompt, untestable (ADR 0016).
- **Replaying every missed occurrence** — rejected by PRD §7.1 T2 (max 1 replay).

## Related

- 0017 (actor model), 0023 (runner the scheduler starts runs through)
