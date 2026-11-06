import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Device log repository")
struct DeviceLogRepositoryTests {
    let database: AppDatabase
    let log: DeviceLogRepository

    init() throws {
        database = try AppDatabase.inMemory()
        log = DeviceLogRepository(database: database)
    }

    static func entry(
        _ device: String,
        _ capability: String,
        _ value: JSONValue,
        at seconds: Double,
        previous: JSONValue? = nil,
        kind: DeviceLogEntry.Kind = .state
    ) -> DeviceLogEntry {
        DeviceLogEntry(
            deviceID: device, capability: capability, value: value, previous: previous, kind: kind,
            observedAt: instant(seconds)
        )
    }

    @Test("distinctCapabilities lists each recorded slug once, sorted")
    func distinctCapabilities() async throws {
        #expect(try await log.distinctCapabilities().isEmpty)
        try await log.append([
            Self.entry("lamp", "power", true, at: 1),
            Self.entry("plug", "custom(1A2B3C4D)", 3, at: 2),
            Self.entry("lamp", "power", false, at: 3),
            Self.entry("lamp", "brightness", 40, at: 4),
        ])
        #expect(try await log.distinctCapabilities() == ["brightness", "custom(1A2B3C4D)", "power"])
    }

    @Test("distinctCapabilities reads state rows only, so the log's kind markers never appear (D-71)")
    func distinctCapabilitiesIgnoresKindMarkers() async throws {
        try await log.append([
            Self.entry("plug", "custom(1A2B3C4D)", 3, at: 1),
            Self.entry("plug", "reachable", false, at: 2, kind: .reachability),
            Self.entry("plug", "device", "Plug", at: 3, kind: .added),
            Self.entry("lamp", "device", "Lamp", at: 4, kind: .removed),
        ])
        #expect(try await log.distinctCapabilities() == ["custom(1A2B3C4D)"])
    }

    @Test("append stores every field and entries reads them back newest first")
    func appendAndRead() async throws {
        try await log.append([
            Self.entry("lamp", "power", true, at: 1, previous: false),
            Self.entry("lamp", "reachable", false, at: 2, kind: .reachability),
            Self.entry("sensor", "temperature", ["c": 21.5], at: 3, previous: .null),
        ])
        let entries = try await log.entries()
        #expect(entries.map(\.observedAt) == [instant(3), instant(2), instant(1)])
        #expect(entries.allSatisfy { $0.id != nil })
        #expect(entries[0].value == ["c": 21.5])
        #expect(entries[0].previous == .null, "a JSON null previous is not the same as an unknown one")
        #expect(entries[1].kind == .reachability)
        #expect(entries[1].previous == nil)
        #expect(entries[2].previous == .bool(false))
        #expect(entries[2].deviceID == "lamp")
        #expect(entries[2].capability == "power")
        try await log.append([])
        #expect(try await log.entries().count == 3)
    }

    @Test("append is one transaction: a bad row rolls back the whole batch")
    func appendIsAtomic() async throws {
        let bad = DeviceLogEntry(deviceID: "x", capability: "c", value: 1, observedAt: instant())
        try await database.write { db in
            try db.execute(sql: """
            CREATE TRIGGER fail_on_x BEFORE INSERT ON device_state_log WHEN NEW.device_id = 'x'
            BEGIN SELECT RAISE(ABORT, 'refused'); END
            """)
        }
        await #expect(throws: DatabaseError.self) {
            try await log.append([Self.entry("ok", "c", 1, at: 0), bad])
        }
        #expect(try await log.entries().isEmpty)
    }

    @Test("filters by device, capability, kinds and time; limit caps the page")
    func filters() async throws {
        try await log.append([
            Self.entry("lamp", "power", true, at: 10),
            Self.entry("lamp", "brightness", 50, at: 20),
            Self.entry("lamp", "reachable", true, at: 30, kind: .reachability),
            Self.entry("fan", "power", false, at: 40),
            Self.entry("fan", "name", "Fan", at: 50, kind: .added),
        ])
        #expect(try await log.entries(matching: DeviceLogQuery(deviceID: "lamp")).count == 3)
        #expect(try await log.entries(matching: DeviceLogQuery(capability: "power")).map(\.deviceID) == ["fan", "lamp"])
        #expect(try await log.entries(matching: DeviceLogQuery(kinds: [.reachability, .added])).count == 2)
        #expect(try await log.entries(matching: DeviceLogQuery(kinds: [])).count == 5, "empty set means every kind")
        let window = try await log.entries(matching: DeviceLogQuery(since: instant(20), until: instant(40)))
        #expect(window.map(\.observedAt) == [instant(30), instant(20)], "since inclusive, until exclusive")
        #expect(try await log.entries(matching: DeviceLogQuery(limit: 2)).map(\.observedAt) == [
            instant(50),
            instant(40),
        ])
        #expect(DeviceLogQuery().limit == 500)
    }

    @Test("the cursor pages without skipping or repeating rows that share a millisecond")
    func paging() async throws {
        try await log.append((0 ..< 7).map { index in
            Self.entry("d\(index)", "c", .number(Double(index)), at: index < 4 ? 5 : 9)
        })
        var seen: [Int64] = []
        var cursor: DeviceLogCursor?
        repeat {
            let page = try await log.entries(matching: DeviceLogQuery(cursor: cursor, limit: 3))
            seen += page.compactMap(\.id)
            cursor = page.last.flatMap(DeviceLogCursor.init(entry:))
            if page.count < 3 {
                break
            }
        } while true
        #expect(seen.count == 7)
        #expect(Set(seen).count == 7)
        let all = try await log.entries()
        #expect(seen == all.compactMap(\.id))
        #expect(all.first?.observedAt == instant(9))
        #expect(DeviceLogCursor(entry: Self.entry("a", "b", 1, at: 0)) == nil)
    }

    @Test("latest returns the newest row for one device and capability")
    func latest() async throws {
        #expect(try await log.latest(deviceID: "lamp", capability: "power") == nil)
        try await log.append([
            Self.entry("lamp", "power", false, at: 1),
            Self.entry("lamp", "power", true, at: 2, previous: false),
            Self.entry("lamp", "brightness", 80, at: 3),
            Self.entry("fan", "power", false, at: 4),
        ])
        let latest = try #require(try await log.latest(deviceID: "lamp", capability: "power"))
        #expect(latest.value == .bool(true))
        #expect(latest.observedAt == instant(2))
    }

    @Test("lastKnownName reads the cached name, removed or present; nil for unknown or blank (D-94)")
    func lastKnownName() async throws {
        #expect(try await log.lastKnownName(of: "lamp") == nil)
        try await log.upsertDevices([
            DeviceCacheRow(id: "lamp", backend: "homekit", name: "Hall Lamp", type: "light"),
            DeviceCacheRow(id: "blank", backend: "homekit", name: "  ", type: "light"),
        ])
        #expect(try await log.lastKnownName(of: "lamp") == "Hall Lamp")
        #expect(try await log.markRemoved("lamp", at: instant(3)))
        #expect(try await log.lastKnownName(of: "lamp") == "Hall Lamp")
        #expect(try await log.lastKnownName(of: "blank") == nil)
        #expect(try await log.lastKnownName(of: "nobody") == nil)
    }

    @Test("upsert writes the cache; markRemoved keeps the row and the history keeps its name")
    func cacheAndRemoval() async throws {
        try await log.upsertDevices([
            DeviceCacheRow(
                id: "lamp", backend: "homekit", name: "Lamp", room: "Office", type: "light",
                capabilities: ["power", "brightness"], lastSeen: instant(1), reachable: true
            ),
            DeviceCacheRow(id: "fan", backend: "homekit", name: "Fan", type: "fan"),
        ])
        try await log.append([Self.entry("lamp", "power", true, at: 2)])
        #expect(try await log.devices().map(\.name) == ["Fan", "Lamp"])

        // A refresh renames the device and keeps last_seen when the new row has none.
        try await log.upsertDevices([
            DeviceCacheRow(id: "lamp", backend: "homekit", name: "Desk lamp", room: "Office", type: "light"),
        ])
        var lamp = try #require(try await log.devices().first { $0.id == "lamp" })
        #expect(lamp.name == "Desk lamp")
        #expect(lamp.lastSeen == instant(1))
        #expect(lamp.capabilities == .array([]))

        #expect(try await log.markRemoved("lamp", at: instant(3)))
        #expect(try await log.markRemoved("nobody", at: instant(3)) == false)
        #expect(try await log.devices().map(\.id) == ["fan"])
        lamp = try #require(try await log.devices(includingRemoved: true).first { $0.id == "lamp" })
        #expect(lamp.removedAt == instant(3))
        #expect(lamp.reachable == false)
        let name = try await database.read { db in
            try String.fetchOne(db, sql: "SELECT device_name FROM builtin_device_events WHERE device_id = 'lamp'")
        }
        #expect(name == "Desk lamp")
        #expect(try await log.entries(matching: DeviceLogQuery(deviceID: "lamp")).count == 1)

        // Re-adding the device clears the mark.
        try await log.upsertDevices([
            DeviceCacheRow(id: "lamp", backend: "homekit", name: "Desk lamp", type: "light", reachable: true),
        ])
        lamp = try #require(try await log.devices().first { $0.id == "lamp" })
        #expect(lamp.removedAt == nil)
        #expect(lamp.reachable)
    }

    @Test("capability names round-trip through the cache; capabilityNames merges devices, present ones winning")
    func capabilityNames() async throws {
        let elevation = "custom(0000000D-0000-1000-8000-0026BB765291)"
        let vendor = "custom(E863F10A-079E-48FF-8F27-9C2605A29F52)"
        try await log.upsertDevices([
            DeviceCacheRow(
                id: "weather", backend: "homekit", name: "Weather", type: "sensor",
                capabilityNames: [elevation: "Elevation", vendor: "Voltage"], lastSeen: instant(2)
            ),
            DeviceCacheRow(
                id: "old", backend: "homekit", name: "Old sensor", type: "sensor",
                capabilityNames: [vendor: "Old voltage", "custom(ABC)": "Retired"], lastSeen: instant(9)
            ),
            DeviceCacheRow(id: "plain", backend: "homekit", name: "Plain", type: "light"),
        ])
        let weather = try #require(try await log.devices().first { $0.id == "weather" })
        #expect(weather.capabilityNames == [elevation: "Elevation", vendor: "Voltage"])
        #expect(try await log.devices().first { $0.id == "plain" }?.capabilityNames == [:])
        let stored = try await database.read { db in
            try String.fetchOne(db, sql: "SELECT capability_names FROM devices_cache WHERE id = 'weather'")
        }
        let expected = #"{"custom(0000000D-0000-1000-8000-0026BB765291)":"Elevation","#
            + #""custom(E863F10A-079E-48FF-8F27-9C2605A29F52)":"Voltage"}"#
        #expect(stored == expected)

        // Both present: the one seen most recently wins.
        #expect(try await log.capabilityNames() == [
            elevation: "Elevation",
            vendor: "Old voltage",
            "custom(ABC)": "Retired",
        ])

        // A removed device still contributes its names, but a present device's name wins over it.
        try await log.markRemoved("old", at: instant(10))
        #expect(try await log.capabilityNames() == [
            elevation: "Elevation",
            vendor: "Voltage",
            "custom(ABC)": "Retired",
        ])

        // An upsert replaces the names.
        try await log.upsertDevices([DeviceCacheRow(
            id: "weather",
            backend: "homekit",
            name: "Weather",
            type: "sensor"
        )])
        #expect(try await log.capabilityNames() == [vendor: "Old voltage", "custom(ABC)": "Retired"])
    }

    @Test("a capability_names value edited outside Sereno is reported, not trusted")
    func invalidCapabilityNames() async throws {
        try await database.write { db in
            try db.execute(sql: """
            INSERT INTO devices_cache (id, backend, name, type, capability_names)
            VALUES ('d', 'homekit', 'D', 'light', '[1]')
            """)
        }
        await #expect(throws: FlowStoreError.self) { try await log.devices() }
        await #expect(throws: FlowStoreError.self) { try await log.capabilityNames() }
    }

    @Test("setReachable updates reachable and last_seen of a cached device; an unknown id is a no-op")
    func setReachable() async throws {
        try await log.upsertDevices([
            DeviceCacheRow(
                id: "lamp",
                backend: "homekit",
                name: "Lamp",
                type: "light",
                lastSeen: instant(1),
                reachable: true
            ),
        ])
        #expect(try await log.setReachable("lamp", reachable: false, at: instant(5)))
        var lamp = try #require(try await log.devices().first)
        #expect(lamp.reachable == false)
        #expect(lamp.lastSeen == instant(5))
        #expect(lamp.name == "Lamp")

        #expect(try await log.setReachable("lamp", reachable: true, at: instant(6)))
        lamp = try #require(try await log.devices().first)
        #expect(lamp.reachable)
        #expect(lamp.lastSeen == instant(6))

        #expect(try await log.setReachable("nobody", reachable: true, at: instant(7)) == false)
        #expect(try await log.devices(includingRemoved: true).map(\.id) == ["lamp"])
    }

    @Test("prune by age deletes rows observed before the cutoff")
    func pruneByAge() async throws {
        try await log.append([
            Self.entry("a", "c", 1, at: 0),
            Self.entry("a", "c", 2, at: 100),
            Self.entry("a", "c", 3, at: 200),
        ])
        let result = try await log.prune(olderThan: instant(100), maxBytes: .max)
        #expect(result.rowsDeleted == 1)
        #expect(try await log.entries().map(\.value) == [3, 2])
        #expect(try await result.remainingBytes == (log.stats().bytes))
    }

    @Test("prune by bytes deletes the oldest rows until the log fits")
    func pruneByBytes() async throws {
        let rows = (0 ..< 6).map { Self.entry("dev", "cap", "xxxx", at: Double($0)) }
        try await log.append(rows)
        let total = try await log.stats().bytes
        let perRow = total / 6
        #expect(perRow * 6 == total, "equal-size rows")
        #expect(perRow == 3 + 3 + 6 + 24, "device_id + capability + value + observed_at")

        let result = try await log.prune(olderThan: instant(-1), maxBytes: perRow * 4 - 1)
        #expect(result.rowsDeleted == 3, "two rows would leave 4 × perRow, still over")
        #expect(result.remainingBytes == perRow * 3)
        #expect(try await log.entries().map(\.observedAt) == [instant(5), instant(4), instant(3)])

        let none = try await log.prune(olderThan: instant(-1), maxBytes: perRow * 3)
        #expect(none.rowsDeleted == 0)
    }

    @Test("applyRetention reads the device log settings")
    func applyRetention() async throws {
        try await log.append([
            Self.entry("a", "c", 1, at: 0),
            Self.entry("a", "c", 2, at: 3 * 86400),
        ])
        try await database.setSetting(SettingsKey.deviceLogRetentionDays, to: 2)
        let result = try await log.applyRetention(now: instant(4 * 86400))
        #expect(result.rowsDeleted == 1)
        try await database.setSetting(SettingsKey.deviceLogMaxBytes, to: 1)
        #expect(try await log.applyRetention(now: instant(4 * 86400)).rowsDeleted == 1)
        #expect(try await log.stats().rows == 0)
    }

    @Test("stats counts rows and bytes and spans oldest to newest")
    func stats() async throws {
        let empty = try await log.stats()
        #expect(empty == DeviceLogStats(rows: 0, bytes: 0, oldest: nil, newest: nil))
        try await log.append([
            Self.entry("dev", "cap", "xxxx", at: 7, previous: "yy"),
            Self.entry("dev", "cap", "xxxx", at: 2),
        ])
        let stats = try await log.stats()
        #expect(stats.rows == 2)
        #expect(stats.bytes == 2 * 36 + 4, "the second row's previous adds its 4 bytes")
        #expect(stats.oldest == instant(2))
        #expect(stats.newest == instant(7))
    }

    @Test("device log settings have their ADR 0030 defaults and read stored values")
    func settings() async throws {
        #expect(SettingsKey.deviceLogEnabled == "device_log.enabled")
        #expect(SettingsKey.deviceLogRetentionDays == "device_log.retention_days")
        #expect(SettingsKey.deviceLogMaxBytes == "device_log.max_bytes")
        #expect(SettingsKey.deviceLogExcludedCapabilities == "device_log.excluded_capabilities")
        #expect(try await database.deviceLogEnabled())
        #expect(try await database.deviceLogRetentionDays() == 30)
        #expect(try await database.deviceLogMaxBytes() == 536_870_912)
        #expect(try await database.deviceLogExcludedCapabilities().isEmpty)

        try await database.setSetting(SettingsKey.deviceLogEnabled, to: false)
        try await database.setSetting(SettingsKey.deviceLogRetentionDays, to: 0)
        try await database.setSetting(SettingsKey.deviceLogMaxBytes, to: 1000)
        try await database.setSetting(SettingsKey.deviceLogExcludedCapabilities, to: ["power_watts", 3, "lux"])
        #expect(try await database.deviceLogEnabled() == false)
        #expect(try await database.deviceLogRetentionDays() == 30, "0 is unusable")
        #expect(try await database.deviceLogMaxBytes() == 1000)
        #expect(try await database.deviceLogExcludedCapabilities() == ["power_watts", "lux"])
        try await database.setSetting(SettingsKey.deviceLogEnabled, to: "yes")
        #expect(try await database.deviceLogEnabled(), "a non-boolean falls back to the default")
    }
}
