// RuntimeSupport — the adapters AppRuntime builds over FlowStore: the Flow provider, the run environment and
// the schedule location (ADR 0023 §2, §4; ADR 0024; ADR 0026 §6).

import FlowEngine
import FlowStore
import Foundation

/// The runner's Flow library over `FlowRepository` (Send to Flow looks Flows up by slug, ADR 0023 §4, in the
/// caller's home, ADR 0041 §3).
struct RepositoryFlowProvider: FlowProvider {
    let repository: FlowRepository

    func flow(slug: Slug) async throws -> Flow? {
        try await repository.flow(slug: slug)
    }

    /// Send to Flow's lookup: the Flow with `slug` in `home` only (`nil` = the Flows without a home).
    func flow(slug: Slug, in home: HomeID?) async throws -> Flow? {
        try await repository.flow(slug: slug, in: home)
    }

    func flow(id: FlowID) async throws -> Flow? {
        try await repository.flow(id: id)
    }

    /// The snapshot a resumed run continues with (ADR 0040 §3; `flow_versions`, PRD §9.1).
    func flow(id: FlowID, version: Int) async throws -> Flow? {
        try await repository.flow(id: id, version: version)
    }
}

/// The Settings › General location for solar schedules (ADR 0024); a read error counts as "no location".
struct SettingsLocationProvider: ScheduleLocationProvider {
    let database: AppDatabase

    func location() async -> ScheduleLocation? {
        guard let value = try? await database.location() else { return nil }
        return ScheduleLocation(latitude: value.latitude, longitude: value.longitude)
    }
}

/// `env` and credential names for every run context (PRD §6.1, ADR 0023 §2): `timezone` is the Mac's zone;
/// `sunrise`/`sunset` are today's, from `SolarCalculator` and the Flow's home's location (else the Settings one),
/// ISO-8601 in that zone, or `null` without a location or on a polar day; credential names come from the
/// `SecretStore`; home names (`flow.home`, ADR 0041 §5) from the `homes` cache.
struct RuntimeEnvironment: RunEnvironment {
    let location: any ScheduleLocationProvider
    let secrets: any SecretStore
    /// The `homes` cache; `nil` knows no home names.
    var homes: HomeRepository?
    var timeZone: @Sendable () -> TimeZone = { TimeZone.current }

    func environment(at now: Date) async -> JSONValue {
        await environment(at: now, place: location.location())
    }

    /// `env` for a Flow in `home`: sunrise and sunset at the home's own location (Settings › General per home), else
    /// at the Settings location (ADR 0041 open question 1; the solar schedules use the same,
    /// ``HomeLocationProvider``).
    func environment(at now: Date, home: HomeID?) async -> JSONValue {
        if let home, let homes, let own = try? await homes.location(of: home) {
            return environment(at: now, place: ScheduleLocation(latitude: own.latitude, longitude: own.longitude))
        }
        return await environment(at: now)
    }

    private func environment(at now: Date, place: ScheduleLocation?) -> JSONValue {
        let zone = timeZone()
        var sunrise = JSONValue.null
        var sunset = JSONValue.null
        if let place {
            let solar = SolarCalculator()
            let style = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone)
            let rise = solar.sunrise(on: now, latitude: place.latitude, longitude: place.longitude, in: zone)
            let set = solar.sunset(on: now, latitude: place.latitude, longitude: place.longitude, in: zone)
            sunrise = rise.map { .string($0.formatted(style)) } ?? .null
            sunset = set.map { .string($0.formatted(style)) } ?? .null
        }
        return ["timezone": .string(zone.identifier), "sunrise": sunrise, "sunset": sunset]
    }

    func credentialNames() async -> [String] {
        await (try? secrets.names()) ?? []
    }

    /// The cached name of the home `id`, removed or not; `nil` when unknown or unreadable.
    func homeName(of id: HomeID) async -> String? {
        await (try? homes?.home(id))??.name
    }
}
