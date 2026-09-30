@testable import FlowEngine
import Foundation
import Testing

/// Reference values for Chicago (41.8781, −87.6298) on 2026-09-30: the `astral` 3.2 Python library gives
/// 06:46:44 / 18:33:28 CDT and the surf-life.blue almanac table 06:45 / 18:35 CDT; this implementation gives
/// 06:46:29 / 18:33:42. Equator at the 2026 March equinox: `astral` 06:04:21 / 18:10:31 UTC, here 06:04:10 /
/// 18:10:41. Tromsø (69.65, 18.96) has midnight sun at the June solstice and polar night at the December one.
@Suite("SolarCalculator")
struct SolarCalculatorTests {
    typealias Fix = ScheduleFixture
    let calculator = SolarCalculator()

    private func minutes(_ date: Date?, from reference: String) -> Double? {
        date.map { $0.timeIntervalSince(Fix.date(reference)) / 60 }
    }

    @Test("Chicago on 2026-09-30: sunrise ≈ 06:46 CDT, sunset ≈ 18:34 CDT (±3 min)")
    func chicago() throws {
        let day = Fix.date("2026-09-30T12:00:00-05:00")
        let sunrise = calculator.sunrise(on: day, latitude: 41.8781, longitude: -87.6298, in: Fix.chicago)
        let sunset = calculator.sunset(on: day, latitude: 41.8781, longitude: -87.6298, in: Fix.chicago)
        let rise = try #require(minutes(sunrise, from: "2026-09-30T06:46:00-05:00"))
        let set = try #require(minutes(sunset, from: "2026-09-30T18:34:00-05:00"))
        #expect(abs(rise) <= 3, "sunrise \(Fix.iso(sunrise) ?? "nil")")
        #expect(abs(set) <= 3, "sunset \(Fix.iso(sunset) ?? "nil")")
    }

    @Test("Any instant of the civil day gives that day's events")
    func civilDay() {
        let early = Fix.date("2026-09-30T00:05:00-05:00")
        let late = Fix.date("2026-09-30T23:55:00-05:00")
        let first = calculator.sunset(on: early, latitude: 41.8781, longitude: -87.6298, in: Fix.chicago)
        let second = calculator.sunset(on: late, latitude: 41.8781, longitude: -87.6298, in: Fix.chicago)
        #expect(first == second)
        #expect(first != nil)
    }

    @Test("Tromsø: no sunset at the June solstice, no sunrise at the December solstice")
    func polar() {
        let june = Fix.date("2026-06-21T12:00:00+02:00")
        let december = Fix.date("2026-12-21T12:00:00+01:00")
        let tromso = Fix.zone("Europe/Oslo")
        #expect(calculator.sunset(on: june, latitude: 69.65, longitude: 18.96, in: tromso) == nil)
        #expect(calculator.sunrise(on: june, latitude: 69.65, longitude: 18.96, in: tromso) == nil)
        #expect(calculator.sunrise(on: december, latitude: 69.65, longitude: 18.96, in: tromso) == nil)
        let march = Fix.date("2026-03-20T12:00:00+01:00")
        #expect(calculator.sunrise(on: march, latitude: 69.65, longitude: 18.96, in: tromso) != nil)
    }

    @Test("Equator at the March equinox: ≈ 06:00 / 18:00 local solar time")
    func equator() throws {
        let day = Fix.date("2026-03-20T12:00:00Z")
        let sunrise = try #require(calculator.sunrise(on: day, latitude: 0, longitude: 0, in: Fix.utc))
        let sunset = try #require(calculator.sunset(on: day, latitude: 0, longitude: 0, in: Fix.utc))
        let noon = sunrise.addingTimeInterval(sunset.timeIntervalSince(sunrise) / 2)
        // Solar noon at longitude 0 is 12:00 UTC plus the equation of time (≈ 7.5 min in late March).
        let noonOffset = noon.timeIntervalSince(Fix.date("2026-03-20T12:00:00Z")) / 60
        #expect(noonOffset > 5 && noonOffset < 10, "noon offset \(noonOffset)")
        // Refraction and the solar radius lengthen the day by a few minutes beyond 12 h.
        let dayLength = sunset.timeIntervalSince(sunrise) / 60
        #expect(dayLength > 720 && dayLength < 730, "day length \(dayLength)")
        let riseSolar = sunrise.timeIntervalSince(noon) / 60 + 720
        #expect(abs(riseSolar - 360) <= 5)
    }

    @Test("A zone far from its meridian still gets the requested civil day's event")
    func farFromMeridian() throws {
        // Kiribati (UTC+14) at longitude −157: the UTC-day computation lands a day off and is re-aimed.
        let kiritimati = Fix.zone("Pacific/Kiritimati")
        let day = Fix.date("2026-09-30T12:00:00+14:00")
        let sunrise = try #require(calculator.sunrise(on: day, latitude: 1.87, longitude: -157.4, in: kiritimati))
        let civil = CivilDateTime(sunrise, in: kiritimati)
        #expect(civil.year == 2026 && civil.month == 9 && civil.day == 30)
        #expect(civil.hour == 6)
    }
}
