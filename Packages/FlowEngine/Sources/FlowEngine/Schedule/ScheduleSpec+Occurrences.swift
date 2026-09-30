// ScheduleSpec+Occurrences — when a schedule fires next, and the latest time it should have fired
// (ADR 0024 "Time zone", "Missed occurrences").

import Foundation

extension ScheduleSpec {
    /// How many candidates the `days_of_week` filter may reject before giving up (≈ five years of days).
    private static let maximumFilterSteps = 5 * 366
    /// How many days a solar search looks ahead: a polar night or midnight sun lasts at most about half a year.
    private static let solarSearchDays = 370

    /// The first occurrence strictly after `date` that `days_of_week` allows, or `nil` when there is none in
    /// reach (a cron date that never exists, a solar schedule without a location, a polar season).
    func nextOccurrence(after date: Date, enabledAt: Date, location: ScheduleLocation?) -> Date? {
        var cursor = date
        for _ in 0 ..< Self.maximumFilterSteps {
            guard let candidate = rawOccurrence(after: cursor, enabledAt: enabledAt, location: location) else {
                return nil
            }
            let civil = CivilDateTime(candidate, in: timeZone)
            guard let daysOfWeek, !daysOfWeek.contains(civil.weekday) else {
                return candidate
            }
            // Skip the rest of a filtered-out day in one step, so a dense schedule stays cheap.
            cursor = max(candidate, civil.startOfNextDay(in: timeZone).addingTimeInterval(-0.001))
        }
        return nil
    }

    /// The latest occurrence in `(start, end]`, or `nil` when there is none (ADR 0024 "Missed occurrences").
    ///
    /// Occurrences are only enumerable forwards, so the search scans windows ending at `end` that grow from an
    /// hour to five years and stops at the first that holds one; a dense schedule is found in the first window.
    func latestOccurrence(after start: Date, through end: Date, enabledAt: Date, location: ScheduleLocation?)
        -> Date?
    {
        let windows: [TimeInterval] = [3600, 86400, 32 * 86400, 366 * 86400, 5 * 366 * 86400]
        for window in windows {
            let from = max(start, end.addingTimeInterval(-window))
            var latest: Date?
            var cursor = from
            while let next = nextOccurrence(after: cursor, enabledAt: enabledAt, location: location), next <= end {
                latest = next
                cursor = next
            }
            if latest != nil || from == start {
                return latest
            }
        }
        return nil
    }

    private func rawOccurrence(after date: Date, enabledAt: Date, location: ScheduleLocation?) -> Date? {
        switch rule {
        case let .cron(expression):
            return expression.nextOccurrence(after: date, in: timeZone)
        case let .interval(seconds):
            // Phase-locked to the enable time: enabledAt + k·interval, k ≥ 1 (ADR 0024).
            let elapsed = date.timeIntervalSince(enabledAt)
            let count = max(1, (elapsed / seconds).rounded(.down) + 1)
            return enabledAt.addingTimeInterval(count * seconds)
        case let .solar(event, offsetMinutes):
            guard let location else { return nil }
            return solarOccurrence(event, offsetMinutes: offsetMinutes, after: date, location: location)
        }
    }

    /// Walks civil days from the day before `date` (a negative offset can pull tomorrow's event into today);
    /// a day with no sunrise or sunset is skipped (ADR 0024 "Polar days").
    private func solarOccurrence(
        _ event: SolarCalculator.Event,
        offsetMinutes: Int,
        after date: Date,
        location: ScheduleLocation
    ) -> Date? {
        let calculator = SolarCalculator()
        let firstDay = CivilDateTime(date, in: timeZone).dayNumber - 1
        for dayNumber in firstDay ..< firstDay + Self.solarSearchDays {
            var civil = CivilDateTime.midnight(ofDay: dayNumber)
            civil.hour = 12
            let noon = civil.instant(in: timeZone)
            guard let instant = calculator.event(
                event, on: noon, latitude: location.latitude, longitude: location.longitude, in: timeZone
            ) else { continue }
            let shifted = instant.addingTimeInterval(TimeInterval(offsetMinutes * 60))
            if shifted > date {
                return shifted
            }
        }
        return nil
    }
}
