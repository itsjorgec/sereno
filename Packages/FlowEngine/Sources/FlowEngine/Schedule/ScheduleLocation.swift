// ScheduleLocation — the coordinates solar schedules are computed for (PRD §7.1 T2, ADR 0024).

/// A latitude/longitude pair in degrees, north- and east-positive (ADR 0024 "sunrise / sunset").
public struct ScheduleLocation: Sendable, Hashable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Supplies the location from Settings › General (the `location.latitude` / `location.longitude` rows, ADR 0024).
///
/// FlowStore implements it over the settings table; the engine never touches CoreLocation (ADR 0016, 0024).
/// `nil` means the user has not set a location, which makes a solar schedule an `invalid_config` error.
public protocol ScheduleLocationProvider: Sendable {
    func location() async -> ScheduleLocation?
}

/// A fixed location, or none: for tests and for callers that already hold the settings values.
public struct FixedScheduleLocation: ScheduleLocationProvider {
    public var value: ScheduleLocation?

    public init(_ value: ScheduleLocation?) {
        self.value = value
    }

    public func location() async -> ScheduleLocation? {
        value
    }
}
