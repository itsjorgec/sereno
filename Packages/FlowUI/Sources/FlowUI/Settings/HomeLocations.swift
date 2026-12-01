// HomeLocations — Settings › General's per-home sunrise and sunset location (ADR 0041 open question 1): with more
// than one home, each home can "use its own location"; a home without one uses the location above (Settings ›
// General's own). Solar schedules use their Flow's home's location. Reads the `homes` cache through FlowStore and
// writes through `AppRuntime.setHomeLocation`. Also the Settings › HomeKit homes list's words (open question 3).

import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Observation

/// One home's row: its name, whether it uses its own location, and the two coordinate fields.
struct HomeLocationRow: Sendable, Hashable, Identifiable {
    var id: HomeID
    var name: String
    var usesOwn: Bool
    var form: LocationForm
    /// The location stored for this home, `nil` when it uses the global one.
    var stored: Coordinates?

    struct Coordinates: Sendable, Hashable {
        var latitude: Double
        var longitude: Double
    }

    /// The text under the row: what its schedules use now.
    var note: String {
        guard let stored else { return "Uses the location above." }
        return "Uses \(LocationForm.text(stored.latitude)), \(LocationForm.text(stored.longitude))."
    }
}

@MainActor
@Observable
final class HomeLocationsModel {
    private(set) var rows: [HomeLocationRow] = []
    /// Why the last save failed, by home.
    private(set) var errors: [HomeID: String] = [:]
    @ObservationIgnored private let runtime: AppRuntime?

    init(runtime: AppRuntime?) {
        self.runtime = runtime
    }

    /// Reads the homes HomeKit reports (missing ones are left out) and their stored locations; no rows with one
    /// home or none, where the location above is the only one.
    func load() async {
        guard let database = await runtime?.database,
              let records = try? await HomeRepository(database: database).homes()
        else {
            rows = []
            return
        }
        rows = Self.rows(from: records)
    }

    nonisolated static func rows(from records: [HomeRecord]) -> [HomeLocationRow] {
        guard records.count > 1 else { return [] }
        return records.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map { record in
            let stored = record.latitude.flatMap { latitude in
                record.longitude.map { HomeLocationRow.Coordinates(latitude: latitude, longitude: $0) }
            }
            return HomeLocationRow(
                id: record.id, name: record.name, usesOwn: stored != nil,
                form: stored.map { LocationForm(latitude: $0.latitude, longitude: $0.longitude) } ?? LocationForm(),
                stored: stored
            )
        }
    }

    func setForm(_ form: LocationForm, for id: HomeID) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].form = form
    }

    /// The switch: on shows the fields (saved with Save); off clears the home's own location at once.
    func setUsesOwn(_ on: Bool, for id: HomeID) async {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].usesOwn = on
        if !on, rows[index].stored != nil {
            await write(nil, for: id)
        }
    }

    /// Save: a valid pair is stored for the home; anything else leaves it as it was with the field's message.
    func save(_ id: HomeID) async {
        guard let row = rows.first(where: { $0.id == id }) else { return }
        guard case let .valid(latitude, longitude) = row.form.outcome else {
            errors[id] = "Enter a latitude and a longitude."
            return
        }
        await write((latitude, longitude), for: id)
    }

    private func write(_ location: (latitude: Double, longitude: Double)?, for id: HomeID) async {
        errors[id] = nil
        do {
            guard let runtime else { throw AppRuntimeError.notRunning }
            try await runtime.setHomeLocation(id, location)
            if let index = rows.firstIndex(where: { $0.id == id }) {
                rows[index].stored = location.map { HomeLocationRow.Coordinates(
                    latitude: $0.latitude,
                    longitude: $0.longitude
                ) }
                rows[index].usesOwn = location != nil
            }
        } catch {
            errors[id] = "Could not save the location."
        }
    }
}

/// Settings › HomeKit's homes list (ADR 0041 open question 3: counts per home here; the menu bar counts all homes).
enum HomeKitHomesText {
    /// "12 devices · 4 Flows, 3 on".
    static func counts(_ home: HomeStatus) -> String {
        let devices = home.deviceCount == 1 ? "1 device" : "\(home.deviceCount) devices"
        let flows = home.flowCount == 1 ? "1 Flow" : "\(home.flowCount) Flows"
        return "\(devices) · \(flows), \(home.enabledFlowCount) on"
    }

    /// The tags after a home's name: "Primary", "Shared", "Missing".
    static func tags(_ home: HomeStatus) -> [String] {
        var tags: [String] = []
        if home.isPrimary {
            tags.append("Primary")
        }
        if home.isAdministrator == false {
            tags.append("Shared")
        }
        if home.isRemoved {
            tags.append("Missing")
        }
        return tags
    }
}
