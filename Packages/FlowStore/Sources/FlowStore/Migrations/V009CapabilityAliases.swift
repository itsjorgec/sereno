// v009_capability_aliases — rewrites stored `custom(<UUID>)` references to the characteristics capability set v2
// mapped to a standard capability (ADR 0034 §7). No schema change: data only, in the migration's transaction.
//
// What it rewrites (`LegacyCapabilityRewrite`):
// - `actions.config` of every `device_event` and `device_action` action, and the same actions inside
//   `flow_versions.snapshot`: a `capability` of the form `custom(<UUID>)` whose characteristic moved, when the
//   referenced devices allow it (below);
// - `device_state_log.capability`, by the row's device type in `devices_cache`;
// - the `device_log.excluded_capabilities` setting, for characteristics that moved on every device type.
//
// A characteristic that moved only on some device types (Active, the covering positions, the security system's
// states) is rewritten only where `devices_cache.type` says the device is one of them; for `device_ids[]` every
// device must be, and `"any"` never is. What is not decidable is left as it is. A Heater-Cooler, Air Purifier, Valve
// or Security System is cached as `unknown` until the first enumeration on this build, so the recorder runs the
// rewrite again for one device when its cached type changes from `unknown` (`AppDatabase.rewriteLegacyCapabilities`).
// The pass is idempotent: a second run finds nothing left to rewrite.
//
// Not rewritten: SQL in dashboard panels and saved Data queries (release note). Downgrade is not supported.
import FlowEngine
import Foundation
import GRDB

/// Migration `v009_capability_aliases` (ADR 0034 §7): the data rewrite, no schema statement.
enum V009CapabilityAliases {
    static func migrate(_ db: Database) throws {
        _ = try LegacyCapabilityRewrite.apply(db: db)
    }
}

/// The ADR 0034 §7 rewrite of stored `custom(<UUID>)` references to the capability their characteristic became.
///
/// The alias table is frozen with the migration: it is DeviceKit's `Capability.legacyCustom` as of capability set
/// v2, in plain strings because FlowStore does not depend on DeviceKit (`LegacyAliasParityTests` in FlowServices
/// checks the two agree).
public enum LegacyCapabilityRewrite {
    /// Where one characteristic went: the new slug, and the device types (`devices_cache.type`) on which it moved;
    /// `nil` for every type.
    public struct Alias: Sendable, Hashable {
        public let slug: String
        public let deviceTypes: Set<String>?

        init(_ slug: String, on deviceTypes: Set<String>? = nil) {
            self.slug = slug
            self.deviceTypes = deviceTypes
        }
    }

    /// What one pass rewrote: rows of `actions`, `flow_versions`, `device_state_log`, and exclusion entries.
    public struct Result: Sendable, Hashable {
        public var actions = 0
        public var snapshots = 0
        public var logRows = 0
        public var exclusions = 0
        /// Action configs and Flow snapshots left as they are because their stored text does not decode as a
        /// `JSONValue` (JSON that `json_valid` accepts and the decoder rejects, such as nesting past
        /// `JSONValue.maxDecodingDepth`): a corrupt row is skipped, never allowed to stop the database from opening.
        /// A count only, for a log line; not part of `total`.
        public var skipped = 0

        public init() {}

        public var total: Int {
            actions + snapshots + logRows + exclusions
        }
    }

    /// Characteristic type UUID (upper case) → its alias (ADR 0034 §2 and §4, read backwards).
    public static let aliases: [String: Alias] = {
        func uuid(_ short: String) -> String {
            "000000\(short)-0000-1000-8000-0026BB765291"
        }
        let coverings: Set = ["window_covering", "door", "window"]
        return [
            uuid("B0"): Alias("on_off", on: ["heater_cooler", "air_purifier", "valve"]),
            uuid("29"): Alias("fan_speed"),
            uuid("28"): Alias("fan_direction"),
            uuid("B6"): Alias("oscillate"),
            uuid("BF"): Alias("fan_mode"),
            uuid("A8"): Alias("fan_mode"),
            uuid("35"): Alias("target_temperature"),
            uuid("33"): Alias("thermostat_mode"),
            uuid("B2"): Alias("thermostat_mode"),
            uuid("0F"): Alias("thermostat_state"),
            uuid("B1"): Alias("thermostat_state"),
            uuid("12"): Alias("heating_threshold"),
            uuid("0D"): Alias("cooling_threshold"),
            uuid("34"): Alias("target_humidity"),
            uuid("CA"): Alias("humidifier_threshold"),
            uuid("C9"): Alias("dehumidifier_threshold"),
            uuid("B4"): Alias("humidifier_mode"),
            uuid("B3"): Alias("humidifier_state"),
            uuid("7C"): Alias("position", on: coverings),
            uuid("6D"): Alias("percent_open", on: coverings),
            uuid("72"): Alias("position_state", on: coverings),
            uuid("24"): Alias("obstruction_detected"),
            uuid("66"): Alias("security_system", on: ["security_system"]),
            uuid("67"): Alias("security_system", on: ["security_system"]),
            uuid("69"): Alias("carbon_monoxide"),
            uuid("90"): Alias("carbon_monoxide_level"),
            uuid("92"): Alias("co2_detected"),
            uuid("7A"): Alias("tampered"),
            uuid("77"): Alias("fault"),
            uuid("79"): Alias("low_battery"),
            uuid("D2"): Alias("in_use"),
            uuid("C6"): Alias("pm2_5"),
            uuid("C7"): Alias("pm10"),
            uuid("C8"): Alias("voc"),
        ]
    }()

    /// The slug a stored `slug` becomes on devices of `types` (one entry per referenced device, `nil` when the cache
    /// does not know it; empty for `"any"`), or `nil` when it stays.
    public static func resolve(_ slug: String, types: [String?]) -> String? {
        guard slug.hasPrefix("custom("), slug.hasSuffix(")") else { return nil }
        let id = slug.dropFirst("custom(".count).dropLast().uppercased()
        guard let alias = aliases[id] else { return nil }
        guard let allowed = alias.deviceTypes else { return alias.slug }
        guard !types.isEmpty, types.allSatisfy({ $0.map(allowed.contains) ?? false }) else { return nil }
        return alias.slug
    }

    /// The whole-database pass the migration runs.
    public static func apply(db: Database) throws -> Result {
        try apply(db: db, scope: nil)
    }

    /// The pass for one device whose cached type is now `type` (the recorder, when a device cached as `unknown`
    /// arrives with its type): the configs that name it, its log rows, and the exclusions.
    public static func apply(db: Database, deviceID: String, type: String) throws -> Result {
        try apply(db: db, scope: (deviceID, type))
    }

    // MARK: - The pass

    private static func apply(db: Database, scope: (id: String, type: String)?) throws -> Result {
        var types = try Dictionary(
            Row.fetchAll(db, sql: "SELECT id, type FROM devices_cache")
                .map { ($0["id"] as String, $0["type"] as String) }
        ) { first, _ in first }
        if let scope {
            types[scope.id] = scope.type
        }
        let rewriter = ConfigRewriter(types: types, scope: scope?.id)
        var result = Result()
        result.actions = try rewriteActions(db, rewriter, skipped: &result.skipped)
        result.snapshots = try rewriteSnapshots(db, rewriter, skipped: &result.skipped)
        result.logRows = try rewriteLog(db, types: types, scope: scope?.id)
        result.exclusions = try rewriteExclusions(db)
        return result
    }

    private static let deviceActionTypes = ["device_event", "device_action"]

    /// A stored JSON column decoded without GRDB's `row[column] as JSONValue?`, which raises a fatal error for a
    /// non-NULL value that does not decode: `nil`, and one more `skipped`, for anything that is not decodable text.
    private static func decodedJSON(_ row: Row, _ column: String, skipped: inout Int) -> JSONValue? {
        guard let text = String.fromDatabaseValue(row[column] as DatabaseValue),
              let value = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        else {
            skipped += 1
            return nil
        }
        return value
    }

    private static func rewriteActions(_ db: Database, _ rewriter: ConfigRewriter, skipped: inout Int) throws -> Int {
        let rows = try Row.fetchAll(db, sql: """
        SELECT id, config FROM actions WHERE type IN ('device_event', 'device_action') AND config LIKE '%custom(%'
        """)
        var count = 0
        for row in rows {
            guard let config = decodedJSON(row, "config", skipped: &skipped),
                  let rewritten = rewriter.rewrite(config) else { continue }
            try db.execute(sql: "UPDATE actions SET config = ? WHERE id = ?", arguments: [rewritten, row["id"]])
            count += 1
        }
        return count
    }

    private static func rewriteSnapshots(
        _ db: Database,
        _ rewriter: ConfigRewriter,
        skipped: inout Int
    ) throws -> Int {
        let rows = try Row.fetchAll(db, sql: "SELECT id, snapshot FROM flow_versions WHERE snapshot LIKE '%custom(%'")
        var count = 0
        for row in rows {
            guard case var .object(flow)? = decodedJSON(row, "snapshot", skipped: &skipped),
                  case var .array(actions)? = flow["actions"] else { continue }
            var changed = false
            for index in actions.indices {
                guard case var .object(action) = actions[index],
                      let type = action["type"]?.stringValue, deviceActionTypes.contains(type),
                      let config = action["config"], let rewritten = rewriter.rewrite(config) else { continue }
                action["config"] = rewritten
                actions[index] = .object(action)
                changed = true
            }
            guard changed else { continue }
            flow["actions"] = .array(actions)
            try db.execute(
                sql: "UPDATE flow_versions SET snapshot = ? WHERE id = ?",
                arguments: [JSONValue.object(flow), row["id"]]
            )
            count += 1
        }
        return count
    }

    /// Aliases for every type rewrite in one `UPDATE` (one scan of the log, devices the cache never saw included);
    /// each type-restricted one in its own, only on rows whose device is cached with an allowed type. The per-device
    /// pass filters on `device_id = ?` (the v001 index seeks it) and takes the device's type from its caller.
    private static func rewriteLog(_ db: Database, types: [String: String], scope: String?) throws -> Int {
        let sorted = aliases.sorted { $0.key < $1.key }.map { (old: "custom(\($0.key))", alias: $0.value) }
        let deviceFilter = scope == nil ? "" : " AND device_id = ?"
        let scopeArguments: StatementArguments = scope.map { [$0] } ?? []
        var count = 0
        let everywhere = sorted.filter { $0.alias.deviceTypes == nil }
        if !everywhere.isEmpty {
            let cases = Array(repeating: "WHEN ? THEN ?", count: everywhere.count).joined(separator: " ")
            let marks = Array(repeating: "?", count: everywhere.count).joined(separator: ", ")
            var arguments = StatementArguments(everywhere.flatMap { [$0.old, $0.alias.slug] })
            arguments += StatementArguments(everywhere.map(\.old))
            arguments += scopeArguments
            try db.execute(
                sql: """
                UPDATE device_state_log SET capability = CASE capability \(cases) END \
                WHERE capability IN (\(marks))\(deviceFilter)
                """,
                arguments: arguments
            )
            count += db.changesCount
        }
        for (old, alias) in sorted {
            guard let allowed = alias.deviceTypes else { continue }
            var arguments: StatementArguments = [alias.slug, old]
            let deviceCondition: String
            if let scope {
                // The device's new type is the one passed in; the cache may not hold it yet.
                guard types[scope].map(allowed.contains) ?? false else { continue }
                deviceCondition = "device_id = ?"
                arguments += [scope]
            } else {
                let marks = Array(repeating: "?", count: allowed.count).joined(separator: ", ")
                deviceCondition = "device_id IN (SELECT id FROM devices_cache WHERE type IN (\(marks)))"
                arguments += StatementArguments(allowed.sorted())
            }
            try db.execute(
                sql: "UPDATE device_state_log SET capability = ? WHERE capability = ? AND \(deviceCondition)",
                arguments: arguments
            )
            count += db.changesCount
        }
        return count
    }

    /// Exclusions apply to every device (ADR 0030 §4), so only aliases for every type rewrite them; a rewritten entry
    /// already present is dropped, the order is kept.
    private static func rewriteExclusions(_ db: Database) throws -> Int {
        let key = SettingsKey.deviceLogExcludedCapabilities
        guard let stored = try Setting.fetchOne(db, key: key)?.value.arrayValue else { return 0 }
        var count = 0
        var list: [JSONValue] = []
        for entry in stored {
            var value = entry
            if let slug = entry.stringValue, let rewritten = resolve(slug, types: []) {
                value = .string(rewritten)
                count += 1
            }
            if !list.contains(value) {
                list.append(value)
            }
        }
        guard count > 0 else { return 0 }
        try Setting(key: key, value: .array(list)).save(db)
        return count
    }
}

/// Rewrites the `capability` of one Device Event / Device Action config, given the cached device types.
private struct ConfigRewriter {
    let types: [String: String]
    /// Only configs that name this device (the per-device pass); `nil` for all.
    let scope: String?

    func rewrite(_ config: JSONValue) -> JSONValue? {
        guard case var .object(members) = config, let slug = members["capability"]?.stringValue else { return nil }
        var ids: [String] = []
        if let id = members["device_id"]?.stringValue {
            ids.append(id)
        }
        if let list = members["device_ids"]?.arrayValue {
            ids += list.compactMap(\.stringValue)
        }
        if let scope, !ids.contains(scope) {
            return nil
        }
        let referenced: [String?] = ids.contains("any") ? [] : ids.map { types[$0] }
        guard let rewritten = LegacyCapabilityRewrite.resolve(slug, types: referenced) else { return nil }
        members["capability"] = .string(rewritten)
        return .object(members)
    }
}

public extension AppDatabase {
    /// Runs the ADR 0034 §7 rewrite again for one device whose cached type is now `type` (a device cached as
    /// `unknown` arrived with its type), in one transaction. Returns counts only.
    func rewriteLegacyCapabilities(deviceID: String, type: String) async throws -> LegacyCapabilityRewrite.Result {
        try await write { db in
            try LegacyCapabilityRewrite.apply(db: db, deviceID: deviceID, type: type)
        }
    }
}
