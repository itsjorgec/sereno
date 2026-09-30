// SolarCalculator — sunrise and sunset by the NOAA solar-position algorithm (PRD §7.1 T2, ADR 0024).
//
// The formulas are NOAA's Global Monitoring Laboratory "General Solar Position Calculations" (the ones behind
// the NOAA Solar Calculator spreadsheet): Julian century, geometric mean longitude and anomaly, equation of
// centre, apparent longitude, corrected obliquity, declination, equation of time, and the hour angle of the
// sun's centre at 90.833° zenith (refraction plus the solar radius). Each event is computed twice, the second
// time at the first pass's instant, which keeps the error around a minute outside the polar circles.

import Foundation

/// Pure sunrise and sunset calculation for a civil date, latitude and longitude (ADR 0024 "sunrise / sunset").
public struct SolarCalculator: Sendable {
    public init() {}

    /// The sunrise on the civil date `date` falls on in `timeZone`, or `nil` when the sun does not rise that
    /// day (polar night or midnight sun). Latitude is north-positive, longitude east-positive, in degrees.
    public func sunrise(on date: Date, latitude: Double, longitude: Double, in timeZone: TimeZone) -> Date? {
        event(.sunrise, on: date, latitude: latitude, longitude: longitude, in: timeZone)
    }

    /// The sunset on the civil date `date` falls on in `timeZone`, or `nil` when the sun does not set that day.
    public func sunset(on date: Date, latitude: Double, longitude: Double, in timeZone: TimeZone) -> Date? {
        event(.sunset, on: date, latitude: latitude, longitude: longitude, in: timeZone)
    }

    // MARK: - Algorithm

    enum Event {
        case sunrise, sunset
    }

    func event(_ event: Event, on date: Date, latitude: Double, longitude: Double, in timeZone: TimeZone) -> Date? {
        let target = CivilDateTime(date, in: timeZone).dayNumber
        var utcDay = target
        // A zone far from its meridian can put the UTC-day event on a neighbouring civil day; re-aim once.
        for _ in 0 ..< 2 {
            guard let instant = utcEvent(event, utcDay: utcDay, latitude: latitude, longitude: longitude) else {
                return nil
            }
            let landed = CivilDateTime(instant, in: timeZone).dayNumber
            if landed == target {
                return instant
            }
            utcDay += target - landed
        }
        return utcEvent(event, utcDay: utcDay, latitude: latitude, longitude: longitude)
    }

    /// The event nearest solar noon of the UTC day `utcDay` (days since 1970-01-01).
    private func utcEvent(_ event: Event, utcDay: Int, latitude: Double, longitude: Double) -> Date? {
        let midnight = Double(utcDay) * 86400
        var minutes = 720 - 4 * longitude
        for _ in 0 ..< 2 {
            let julianDay = (midnight + minutes * 60) / 86400 + 2_440_587.5
            guard let found = eventMinutes(event, julianDay: julianDay, latitude: latitude, longitude: longitude)
            else { return nil }
            minutes = found
        }
        return Date(timeIntervalSince1970: midnight + minutes * 60)
    }

    /// Minutes after UTC midnight of the event, NOAA "General Solar Position Calculations".
    private func eventMinutes(_ event: Event, julianDay: Double, latitude: Double, longitude: Double) -> Double? {
        let sun = SolarPosition(julianDay: julianDay)
        let lat = latitude.radians
        let cosHourAngle = cos(90.833.radians) / (cos(lat) * cos(sun.declination))
            - tan(lat) * tan(sun.declination)
        guard cosHourAngle >= -1, cosHourAngle <= 1 else { return nil }
        let hourAngle = acos(cosHourAngle).degrees
        let noon = 720 - 4 * longitude - sun.equationOfTime
        return event == .sunrise ? noon - 4 * hourAngle : noon + 4 * hourAngle
    }
}

/// The sun's declination (radians) and the equation of time (minutes) at a Julian day (NOAA).
struct SolarPosition {
    let declination: Double
    let equationOfTime: Double

    init(julianDay: Double) {
        let century = (julianDay - 2_451_545) / 36525
        let meanLongitude = (280.46646 + century * (36000.76983 + century * 0.0003032))
            .truncatingRemainder(dividingBy: 360)
        let meanAnomaly = 357.52911 + century * (35999.05029 - 0.0001537 * century)
        let eccentricity = 0.016708634 - century * (0.000042037 + 0.0000001267 * century)
        let anomaly = meanAnomaly.radians
        let centre = sin(anomaly) * (1.914602 - century * (0.004817 + 0.000014 * century))
            + sin(2 * anomaly) * (0.019993 - 0.000101 * century)
            + sin(3 * anomaly) * 0.000289
        let omega = (125.04 - 1934.136 * century).radians
        let apparentLongitude = (meanLongitude + centre - 0.00569 - 0.00478 * sin(omega)).radians
        let meanObliquity = 23 + (26 + (21.448 - century * (46.815 + century * (0.00059 - century * 0.001813))) / 60)
            / 60
        let obliquity = (meanObliquity + 0.00256 * cos(omega)).radians
        declination = asin(sin(obliquity) * sin(apparentLongitude))

        let yTerm = pow(tan(obliquity / 2), 2)
        let longitude = meanLongitude.radians
        let equation = yTerm * sin(2 * longitude)
            - 2 * eccentricity * sin(anomaly)
            + 4 * eccentricity * yTerm * sin(anomaly) * cos(2 * longitude)
            - 0.5 * yTerm * yTerm * sin(4 * longitude)
            - 1.25 * eccentricity * eccentricity * sin(2 * anomaly)
        equationOfTime = 4 * equation.degrees
    }
}

private extension Double {
    var radians: Double {
        self * .pi / 180
    }

    var degrees: Double {
        self * 180 / .pi
    }
}
