// HomesRepositoryTests — the store side of ADR 0041: homes, Flows per home, dashboards per home, devices' homes,
// the selected home, the query guard and `:home`. Invented homes and devices only.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Homes in the store (ADR 0041)")
struct HomesRepositoryTests {
    static let homeA = HomeID("home-a")
    static let beach = HomeID("beach-house")

    static func database(withHomes: Bool = true) async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        if withHomes {
            try await HomeRepository(database: database).upsert([
                HomeUpsert(id: homeA, name: "Home A", isPrimary: true), HomeUpsert(id: beach, name: "Beach House"),
            ], at: instant())
        }
        return database
    }

    // MARK: HomeRepository

    @Test("upsert lists homes by name, keeps one primary and never touches the location")
    func upsertAndList() async throws {
        let database = try await Self.database()
        let homes = HomeRepository(database: database)
        #expect(try await homes.homes().map(\.name) == ["Beach House", "Home A"])
        #expect(try await homes.primaryHome()?.id == Self.homeA)
        try await homes.setLocation(of: Self.beach, (latitude: 36.5, longitude: -4.9))
        try await homes.upsert([HomeUpsert(id: Self.beach, name: "Beach House", isPrimary: true)], at: instant(60))
        let beach = try #require(try await homes.home(Self.beach))
        #expect(beach.isPrimary)
        #expect(beach.updatedAt == instant(60))
        #expect(beach.latitude == 36.5 && beach.longitude == -4.9)
        #expect(try await homes.home(Self.homeA)?.isPrimary == false)
        #expect(try await homes.primaryHome()?.id == Self.beach)
        try await homes.upsert([])
    }

    @Test("several homes flagged primary count as none: the store keeps no two primaries, as the hub does")
    func severalPrimaries() async throws {
        let database = try await Self.database()
        let homes = HomeRepository(database: database)
        try await homes.upsert([
            HomeUpsert(id: Self.homeA, name: "Home A", isPrimary: true),
            HomeUpsert(id: Self.beach, name: "Beach House", isPrimary: true),
        ], at: instant(60))
        #expect(try await homes.homes().filter(\.isPrimary).isEmpty)
        #expect(try await homes.primaryHome()?.id == Self.beach, "the first by name")
    }

    @Test("a missing home is marked, not deleted; its return clears the mark; primary falls back to the first by name")
    func removedHomes() async throws {
        let database = try await Self.database()
        let homes = HomeRepository(database: database)
        #expect(try await homes.markRemoved(allExcept: [Self.beach], at: instant(10)) == [Self.homeA])
        #expect(try await homes.markRemoved(allExcept: [Self.beach], at: instant(20)).isEmpty)
        #expect(try await homes.markRemoved(Self.homeA, at: instant(30)))
        #expect(try await homes.home(Self.homeA)?.removedAt == instant(10), "the first date is kept")
        #expect(try await !homes.markRemoved(HomeID("nowhere")))
        #expect(try await homes.homes().map(\.id) == [Self.beach])
        #expect(try await homes.homes(includingRemoved: true).count == 2)
        #expect(try await homes.primaryHome()?.id == Self.beach, "the primary is gone: the first present by name")
        try await homes.upsert([HomeUpsert(id: Self.homeA, name: "Home A")])
        #expect(try await homes.home(Self.homeA)?.removedAt == nil)
        _ = try await homes.markRemoved(allExcept: [], at: instant())
        #expect(try await homes.primaryHome() == nil)
    }

    @Test("a home's own location wins over Settings › General; out of range and unknown homes are refused")
    func location() async throws {
        let database = try await Self.database()
        let homes = HomeRepository(database: database)
        #expect(try await homes.effectiveLocation(of: Self.beach) == nil)
        try await database.setLocation(latitude: 41.9, longitude: -87.6)
        #expect(try await homes.effectiveLocation(of: Self.beach)?.latitude == 41.9)
        #expect(try await homes.effectiveLocation(of: nil)?.longitude == -87.6)
        try await homes.setLocation(of: Self.beach, (latitude: 36.5, longitude: -4.9))
        #expect(try await homes.location(of: Self.beach)?.latitude == 36.5)
        #expect(try await homes.effectiveLocation(of: Self.beach)?.longitude == -4.9)
        #expect(try await homes.effectiveLocation(of: Self.homeA)?.latitude == 41.9)
        try await homes.setLocation(of: Self.beach, nil)
        #expect(try await homes.location(of: Self.beach) == nil)
        await #expect(throws: HomeRepositoryError.invalidLocation) {
            try await homes.setLocation(of: Self.beach, (latitude: 91, longitude: 0))
        }
        await #expect(throws: HomeRepositoryError.invalidLocation) {
            try await homes.setLocation(of: Self.beach, (latitude: 0, longitude: -181))
        }
        await #expect(throws: HomeRepositoryError.unknownHome(HomeID("nowhere"))) {
            try await homes.setLocation(of: HomeID("nowhere"), (latitude: 1, longitude: 1))
        }
        #expect(try await homes.location(of: HomeID("nowhere")) == nil)
        #expect(!HomeRepositoryError.invalidLocation.description.isEmpty)
        #expect(!HomeRepositoryError.unknownHome(Self.beach).description.contains("beach"))
    }

    // MARK: Flows

    @Test("the same slug lives in two homes; lookups are per home; a stored home never changes")
    func flowsPerHome() async throws {
        let database = try await Self.database()
        let flows = FlowRepository(database: database)
        let inA = try await flows.save(Flow(slug: "notify_all", name: "Notify all", homeID: Self.homeA), at: instant())
        let inBeach = try await flows.save(
            Flow(slug: "notify_all", name: "Notify all", homeID: Self.beach), at: instant()
        )
        let loose = try await flows.save(Flow(slug: "notify_all", name: "Loose"), at: instant())
        #expect(try await flows.flow(slug: "notify_all", in: Self.homeA) == inA)
        #expect(try await flows.flow(slug: "notify_all", in: Self.beach) == inBeach)
        #expect(try await flows.flow(slug: "notify_all", in: nil) == loose)
        #expect(try await flows.flow(slug: "notify_all") == loose, "any home: the unassigned one first")
        #expect(try await flows.flow(slug: "missing", in: Self.homeA) == nil)
        #expect(try await flows.flows(in: Self.beach).map(\.id) == [inBeach.id])
        #expect(try await flows.allFlows().count == 3)

        var moved = inBeach
        moved.homeID = Self.homeA
        moved.slug = "notify_beach"
        let saved = try await flows.save(moved, at: instant(60))
        #expect(saved.homeID == Self.beach)
        #expect(try await flows.flow(id: inBeach.id)?.homeID == Self.beach)

        await #expect(throws: DatabaseError.self, "the slug is taken in that home") {
            try await flows.save(Flow(slug: "notify_all", name: "Again", homeID: Self.homeA))
        }
        await #expect(throws: DatabaseError.self, "the home must be in homes") {
            try await flows.save(Flow(slug: "elsewhere", name: "Elsewhere", homeID: HomeID("nowhere")))
        }
    }

    @Test("the assignment sets a home only on unassigned Flows, with no version bump; snapshots follow the row")
    func assignHomes() async throws {
        let database = try await Self.database()
        let flows = FlowRepository(database: database)
        let loose = try await flows.save(Flow(slug: "porch", name: "Porch"), at: instant())
        let homed = try await flows.save(Flow(slug: "deck", name: "Deck", homeID: Self.homeA), at: instant())
        let assigned = try await flows.assignHomes([loose.id: Self.beach, homed.id: Self.beach, FlowID(): Self.beach])
        #expect(assigned == [loose.id])
        let reloaded = try #require(try await flows.flow(id: loose.id))
        #expect(reloaded.homeID == Self.beach)
        #expect(reloaded.version == loose.version)
        #expect(try await flows.flow(id: homed.id)?.homeID == Self.homeA)
        #expect(try await flows.versions(of: loose.id).count == 1)
        #expect(
            try await flows.flow(id: loose.id, atVersion: loose.version)?.homeID == Self.beach,
            "a snapshot taken before the assignment resumes in the Flow's home"
        )
        #expect(try await flows.flow(id: loose.id, atVersion: 99) == nil)
    }

    @Test("a slug already taken in the target home leaves that Flow unassigned without failing the others")
    func assignHomesSlugTaken() async throws {
        let database = try await Self.database()
        let flows = FlowRepository(database: database)
        // Made in Beach House while an unassigned `notify_all` (from a launch without homes) was still waiting.
        _ = try await flows.save(Flow(slug: "notify_all", name: "Notify all", homeID: Self.beach), at: instant())
        let clash = try await flows.save(Flow(slug: "notify_all", name: "Notify all"), at: instant())
        let other = try await flows.save(Flow(slug: "porch", name: "Porch"), at: instant())
        let assigned = try await flows.assignHomes([clash.id: Self.beach, other.id: Self.beach])
        #expect(assigned == [other.id])
        #expect(try await flows.flow(id: clash.id)?.homeID == nil)
        #expect(try await flows.flow(id: other.id)?.homeID == Self.beach)
        #expect(try await flows.assignHomes([clash.id: Self.homeA]) == [clash.id], "another home is still free")
    }

    // MARK: Dashboards

    @Test("a dashboard's home is stored; the list for a home adds the All-homes dashboards")
    func dashboards() async throws {
        let database = try await Self.database()
        let dashboards = DashboardRepository(database: database)
        try await dashboards.save(DashboardRecord(
            id: "d-1",
            slug: "beach",
            name: "Beach",
            definition: "{}",
            homeID: Self.beach
        ))
        try await dashboards.save(DashboardRecord(id: "d-2", slug: "all", name: "All", definition: "{}"))
        try await dashboards.save(DashboardRecord(
            id: "d-3",
            slug: "main",
            name: "Main",
            definition: "{}",
            homeID: Self.homeA
        ))
        #expect(try await dashboards.list(home: Self.beach).map(\.slug) == ["all", "beach"])
        #expect(try await dashboards.list(home: Self.homeA).map(\.slug) == ["all", "main"])
        #expect(try await dashboards.list().count == 3)
        #expect(try await dashboards.load(slug: "beach")?.homeID == Self.beach)
        var all = try #require(try await dashboards.load(slug: "beach"))
        all.homeID = nil
        try await dashboards.save(all)
        #expect(try await dashboards.load(slug: "beach")?.homeID == nil, "the Home setting can change")
    }

    // MARK: Devices

    @Test("devices_cache keeps a device's home when an update carries none; deviceHomes lists the known ones")
    func deviceHomes() async throws {
        let database = try await Self.database()
        let log = DeviceLogRepository(database: database)
        try await log.upsertDevices([
            DeviceCacheRow(
                id: "homekit:LAMP:1",
                backend: "homekit",
                name: "Living Room Lamp",
                type: "light",
                homeID: Self.homeA
            ),
            DeviceCacheRow(id: "homekit:PORCH:1", backend: "homekit", name: "Porch Light", type: "light"),
        ])
        try await log.upsertDevices([
            DeviceCacheRow(id: "homekit:LAMP:1", backend: "homekit", name: "Lamp", type: "light"),
            DeviceCacheRow(
                id: "homekit:PORCH:1",
                backend: "homekit",
                name: "Porch Light",
                type: "light",
                homeID: Self.beach
            ),
        ])
        #expect(try await log.deviceHomes() == ["homekit:LAMP:1": Self.homeA, "homekit:PORCH:1": Self.beach])
        #expect(try await log.devices().first { $0.name == "Lamp" }?.homeID == Self.homeA)
    }

    // MARK: Settings

    @Test("homes.selected stores a home id and clears with nil")
    func selectedHome() async throws {
        let database = try AppDatabase.inMemory()
        #expect(SettingsKey.selectedHome == "homes.selected")
        #expect(try await database.selectedHome() == nil)
        try await database.setSelectedHome(Self.beach)
        #expect(try await database.selectedHome() == Self.beach)
        try await database.setSelectedHome(nil)
        #expect(try await database.selectedHome() == nil)
        try await database.setSetting(SettingsKey.selectedHome, to: "")
        #expect(try await database.selectedHome() == nil)
    }

    // MARK: Queries

    /// Two homes, a device in each with one log row, and a Flow in each with one run.
    static func populated() async throws -> AppDatabase {
        let database = try await Self.database()
        try await DeviceLogRepository(database: database).upsertDevices([
            DeviceCacheRow(
                id: "homekit:LAMP:1",
                backend: "homekit",
                name: "Living Room Lamp",
                type: "light",
                homeID: homeA
            ),
            DeviceCacheRow(
                id: "homekit:PORCH:1",
                backend: "homekit",
                name: "Porch Light",
                type: "light",
                homeID: beach
            ),
        ])
        try await DeviceLogRepository(database: database).append([
            DeviceLogEntry(deviceID: "homekit:LAMP:1", capability: "on_off", value: true, observedAt: instant()),
            DeviceLogEntry(deviceID: "homekit:PORCH:1", capability: "on_off", value: false, observedAt: instant(1)),
        ])
        let flows = FlowRepository(database: database)
        let trigger = Action(slug: "start", type: .webhook, name: "Start", config: ["path": "p"])
        for (slug, home) in [("lamp", homeA), ("porch", beach)] {
            let flow = try await flows.save(Flow(
                slug: Slug(rawValue: slug) ?? "x",
                name: slug,
                actions: [trigger]
                    .map { var action = $0
                        action.id = ActionID()
                        return action
                    },
                homeID: home
            ))
            try await RunRepository(database: database).recordRunStarted(Run(
                flowID: flow.id, flowVersion: flow.version, triggerActionID: flow.actions.first?.id,
                status: .running, startedAt: instant()
            ))
        }
        return database
    }

    @Test("the built-in views carry home_id and the home's name")
    func viewsCarryTheHome() async throws {
        let tables = try await Self.populated().userTables
        let events = try await tables
            .query(sql: "SELECT device_name, home_id, home FROM builtin_device_events ORDER BY id")
        #expect(events.rows == [
            ["Living Room Lamp", "home-a", "Home A"],
            ["Porch Light", "beach-house", "Beach House"],
        ])
        #expect(!events.tablesRead.contains("homes"), "a lookup the panels never refresh on")
        let flows = try await tables.query(sql: "SELECT slug, home_id, home FROM builtin_flows ORDER BY slug")
        #expect(flows.rows == [["lamp", "home-a", "Home A"], ["porch", "beach-house", "Beach House"]])
        let runs = try await tables.query(sql: "SELECT flow_slug, home FROM builtin_flow_runs ORDER BY flow_slug")
        #expect(runs.rows == [["lamp", "Home A"], ["porch", "Beach House"]])
        let grouped = try await tables.query(sql: "SELECT home, count(*) FROM builtin_device_events GROUP BY home")
        #expect(grouped.rows.count == 2)
    }

    @Test("homes is read only through the views: naming it is refused, whatever the column")
    func homesRefusedByName() async throws {
        let database = try await Self.populated()
        for sql in [
            "SELECT * FROM homes", "SELECT name FROM homes", "SELECT latitude FROM homes",
            "SELECT e.device_name, h.name FROM builtin_device_events e JOIN homes h ON h.id = e.home_id",
            "SELECT count(*) FROM homes",
        ] {
            let error = await #expect(throws: QueryError.self, "\(sql)") {
                try await database.userTables.query(sql: sql)
            }
            #expect(error?.kind == .forbiddenTable("homes"), "\(sql)")
        }
        try await database.read { db in
            let region = try db.makeStatement(sql: "SELECT latitude FROM homes").databaseRegion
            #expect(throws: QueryError.self) { try UserTables.checkTables(read: region, db: db) }
        }
        _ = try await database.userTables.query(sql: "SELECT home_id FROM devices_cache")
    }

    @Test(":home binds the dashboard's home id, or NULL for All homes")
    func homeParameter() async throws {
        let tables = try await Self.populated().userTables
        let sql = """
        SELECT device_name FROM builtin_device_events WHERE (:home IS NULL OR home_id = :home) ORDER BY id
        """
        func run(_ home: HomeID?) async throws -> QueryResult {
            try await tables.query(
                sql: sql, parameters: PanelQueryParameters(
                    from: instant(),
                    to: instant(60),
                    bucketSeconds: 60,
                    home: home
                ), deadline: .seconds(2)
            )
        }
        let beach = try await run(Self.beach)
        #expect(beach.rows == [["Porch Light"]])
        #expect(beach.parameterNames == [":home"])
        #expect(!beach.usesTimeRange)
        #expect(try await run(nil).rows.count == 2)
        #expect(PanelQueryParameters.names.contains(":home"))
        #expect(PanelQueryParameters(from: instant(), to: instant(), bucketSeconds: 1).home == nil)
    }
}
