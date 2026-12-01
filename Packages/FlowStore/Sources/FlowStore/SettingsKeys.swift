// SettingsKeys — the `settings` keys the runtime reads, their defaults and typed accessors
// (PRD §9.1 `settings`; ADR 0023 §4, ADR 0024).
import FlowEngine
import Foundation
import GRDB

/// Keys of `settings(key, value JSON)` that the engine reads (PRD §9.1).
public enum SettingsKey {
    /// Runs executing at once across all Flows (ADR 0017, ADR 0023 §4). Default ``SettingsDefault/maxConcurrentRuns``.
    public static let maxConcurrentRuns = "runner.max_concurrent_runs"
    /// Run history older than this many days is pruned (PRD §9.1). Default ``SettingsDefault/retentionDays``.
    public static let retentionDays = "retention.days"
    /// Run payloads are pruned oldest-first above this many bytes (PRD §9.1).
    /// Default ``SettingsDefault/retentionMaxBytes``.
    public static let retentionMaxBytes = "retention.max_bytes"
    /// Whether device events are recorded into the device log (ADR 0030). Default ``SettingsDefault/deviceLogEnabled``.
    public static let deviceLogEnabled = "device_log.enabled"
    /// Device log rows older than this many days are pruned (ADR 0030 §4).
    /// Default ``SettingsDefault/deviceLogRetentionDays``.
    public static let deviceLogRetentionDays = "device_log.retention_days"
    /// Device log rows are pruned oldest-first above this many bytes (ADR 0030 §4).
    /// Default ``SettingsDefault/deviceLogMaxBytes``.
    public static let deviceLogMaxBytes = "device_log.max_bytes"
    /// Capability names the recorder does not log, a JSON array of strings (ADR 0030 §4). Default empty.
    public static let deviceLogExcludedCapabilities = "device_log.excluded_capabilities"
    /// Home latitude in degrees, for sunrise/sunset schedules (ADR 0024). No default.
    public static let latitude = "location.latitude"
    /// Home longitude in degrees, for sunrise/sunset schedules (ADR 0024). No default.
    public static let longitude = "location.longitude"
    /// `true` once the "Automation health" dashboard has been seeded into this database (D-124), so a user who
    /// deletes or renames it never gets it back. Absent until the first seed.
    public static let automationHealthSeeded = "dashboards.seeded.automation_health"
    /// Whether Settings › MCP ("Allow MCP clients on this Mac") lets the MCP server listen (ADR 0039 §6). Default
    /// ``SettingsDefault/mcpEnabled``.
    /// Never exported: a restored backup leaves MCP access off.
    public static let mcpEnabled = "mcp.enabled"
    /// The MCP server's loopback port (ADR 0039 §1). Default ``SettingsDefault/mcpPort``. Never exported.
    public static let mcpPort = "mcp.port"
    /// The public origin of the user's tunnel to the approvals listener, `https://<host>[:port]` (ADR 0040 §6).
    /// No default. Never exported: the tunnel is this Mac's.
    public static let approvalsPublicURL = "approvals.public_url"
    /// The approvals listener's loopback port (ADR 0040 §5). Default ``SettingsDefault/approvalsPort``. Never
    /// exported.
    public static let approvalsPort = "approvals.port"
    /// The home the window shows (ADR 0041 §2): a `HomeID` string. It scopes what the UI shows and where new things
    /// go, never what runs; MCP tools use it when they name no home (§8). Absent until a home is chosen; the
    /// primary home is the default.
    public static let selectedHome = "homes.selected"
}

/// Values used when a key is absent or unusable (PRD §9.1, ADR 0023 §4).
public enum SettingsDefault {
    /// ADR 0017 / ADR 0023 §4: 8 concurrent runs.
    public static let maxConcurrentRuns = 8
    /// PRD §9.1: 30 days.
    public static let retentionDays = 30
    /// PRD §9.1: 500 MB, read as 500 MiB (524 288 000 bytes).
    public static let retentionMaxBytes = 500 * 1024 * 1024
    /// ADR 0030: the device log records by default.
    public static let deviceLogEnabled = true
    /// ADR 0030 §4, PRD §9.1: 30 days.
    public static let deviceLogRetentionDays = 30
    /// ADR 0030 §4 as accepted (2026-10-30): 512 MiB.
    public static let deviceLogMaxBytes = 512 * 1024 * 1024
    /// ADR 0030 §4: no capability is excluded.
    public static let deviceLogExcludedCapabilities: [String] = []
    /// ADR 0039 §6: MCP access is off until the owner turns it on.
    public static let mcpEnabled = false
    /// ADR 0039 §1, PRD §5.4: port 8643.
    public static let mcpPort = 8643
    /// ADR 0040 §5, PRD §5.4: port 8645.
    public static let approvalsPort = 8645
}

public extension AppDatabase {
    /// The stored value for `key`, or `nil`.
    func setting(_ key: String) async throws -> JSONValue? {
        try await read { db in
            try Setting.fetchOne(db, key: key)?.value
        }
    }

    /// Writes (inserting or replacing) the value for `key`.
    func setSetting(_ key: String, to value: JSONValue) async throws {
        try await write { db in
            try Setting(key: key, value: value).save(db)
        }
    }

    /// ``SettingsKey/maxConcurrentRuns``: a whole number ≥ 1, else the default.
    func maxConcurrentRuns() async throws -> Int {
        try await positiveInt(SettingsKey.maxConcurrentRuns) ?? SettingsDefault.maxConcurrentRuns
    }

    /// ``SettingsKey/retentionDays``: a whole number ≥ 1, else the default.
    func retentionDays() async throws -> Int {
        try await positiveInt(SettingsKey.retentionDays) ?? SettingsDefault.retentionDays
    }

    /// ``SettingsKey/retentionMaxBytes``: a whole number ≥ 1, else the default.
    func retentionMaxBytes() async throws -> Int {
        try await positiveInt(SettingsKey.retentionMaxBytes) ?? SettingsDefault.retentionMaxBytes
    }

    /// ``SettingsKey/deviceLogEnabled``: a boolean, else the default.
    func deviceLogEnabled() async throws -> Bool {
        try await setting(SettingsKey.deviceLogEnabled)?.boolValue ?? SettingsDefault.deviceLogEnabled
    }

    /// ``SettingsKey/deviceLogRetentionDays``: a whole number ≥ 1, else the default.
    func deviceLogRetentionDays() async throws -> Int {
        try await positiveInt(SettingsKey.deviceLogRetentionDays) ?? SettingsDefault.deviceLogRetentionDays
    }

    /// ``SettingsKey/deviceLogMaxBytes``: a whole number ≥ 1, else the default.
    func deviceLogMaxBytes() async throws -> Int {
        try await positiveInt(SettingsKey.deviceLogMaxBytes) ?? SettingsDefault.deviceLogMaxBytes
    }

    /// ``SettingsKey/deviceLogExcludedCapabilities``: the strings of a stored array (other elements are
    /// ignored), else the default.
    func deviceLogExcludedCapabilities() async throws -> [String] {
        guard let array = try await setting(SettingsKey.deviceLogExcludedCapabilities)?.arrayValue else {
            return SettingsDefault.deviceLogExcludedCapabilities
        }
        return array.compactMap(\.stringValue)
    }

    /// Adds `capability` to ``SettingsKey/deviceLogExcludedCapabilities`` (at the end) or removes it, in one write
    /// transaction so a concurrent edit is not lost; the other entries keep their order. Returns the stored list.
    /// The exclusion applies to the capability on every device (ADR 0030 §4).
    @discardableResult
    func setDeviceLogCapability(_ capability: String, excluded: Bool) async throws -> [String] {
        try await write { db in
            let stored = try Setting.fetchOne(db, key: SettingsKey.deviceLogExcludedCapabilities)?.value.arrayValue
            var list = stored?.compactMap(\.stringValue) ?? SettingsDefault.deviceLogExcludedCapabilities
            if excluded {
                if !list.contains(capability) {
                    list.append(capability)
                }
            } else {
                list.removeAll { $0 == capability }
            }
            try Setting(key: SettingsKey.deviceLogExcludedCapabilities, value: .array(list.map(JSONValue.string)))
                .save(db)
            return list
        }
    }

    /// The home coordinates for solar schedules (ADR 0024), or `nil` unless both keys hold numbers in range
    /// (latitude −90…90, longitude −180…180).
    func location() async throws -> (latitude: Double, longitude: Double)? {
        let values = try await read { db in
            try (
                Setting.fetchOne(db, key: SettingsKey.latitude)?.value.doubleValue,
                Setting.fetchOne(db, key: SettingsKey.longitude)?.value.doubleValue
            )
        }
        guard let latitude = values.0, let longitude = values.1,
              (-90 ... 90).contains(latitude), (-180 ... 180).contains(longitude) else { return nil }
        return (latitude, longitude)
    }

    /// Stores the home coordinates (ADR 0024).
    func setLocation(latitude: Double, longitude: Double) async throws {
        try await write { db in
            try Setting(key: SettingsKey.latitude, value: .number(latitude)).save(db)
            try Setting(key: SettingsKey.longitude, value: .number(longitude)).save(db)
        }
    }

    /// ``SettingsKey/selectedHome``: the stored home id, or `nil` when none is stored (or it is not a non-empty
    /// string). It may name a home that has since been removed; callers fall back to the primary home.
    func selectedHome() async throws -> HomeID? {
        guard let text = try await setting(SettingsKey.selectedHome)?.stringValue, !text.isEmpty else { return nil }
        return HomeID(text)
    }

    /// Stores the selected home, or removes the key with `nil`.
    func setSelectedHome(_ home: HomeID?) async throws {
        try await write { db in
            if let home {
                try Setting(key: SettingsKey.selectedHome, value: .string(home.rawValue)).save(db)
            } else {
                _ = try Setting.deleteOne(db, key: SettingsKey.selectedHome)
            }
        }
    }

    /// ``SettingsKey/approvalsPort``: a whole number 0…65535 (`0` lets the system pick, for tests), else the
    /// default.
    func approvalsPort() async throws -> Int {
        guard let value = try await setting(SettingsKey.approvalsPort)?.intValue, (0 ... 65535).contains(value) else {
            return SettingsDefault.approvalsPort
        }
        return value
    }

    /// ``SettingsKey/approvalsPublicURL``: the stored origin, normalised again on read, or `nil`.
    func approvalsPublicURL() async throws -> String? {
        try await setting(SettingsKey.approvalsPublicURL)?.stringValue.flatMap(Self.normalizedPublicURL)
    }

    /// Stores what the user typed as ``SettingsKey/approvalsPublicURL`` after ``normalizedPublicURL(_:)``; text
    /// that normalises to nothing (empty, no host) removes the key. Returns what was stored.
    @discardableResult
    func setApprovalsPublicURL(_ text: String) async throws -> String? {
        let normalized = Self.normalizedPublicURL(text)
        try await write { db in
            if let normalized {
                try Setting(key: SettingsKey.approvalsPublicURL, value: .string(normalized)).save(db)
            } else {
                _ = try Setting.deleteOne(db, key: SettingsKey.approvalsPublicURL)
            }
        }
        return normalized
    }

    /// `https://<host>[:port]` from what the user pasted (ADR 0040 §6): `https://` assumed when no scheme is
    /// given, an `http://` scheme upgraded, any user info, path, query and fragment stripped, the host
    /// lower-cased. `nil` when there is no host or the scheme is something else.
    static func normalizedPublicURL(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = components.host?.lowercased(), !host.isEmpty,
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" })
        else { return nil }
        let port = components.port.map { ":\($0)" } ?? ""
        return "https://" + host + port
    }

    private func positiveInt(_ key: String) async throws -> Int? {
        guard let value = try await setting(key)?.intValue, value >= 1 else { return nil }
        return value
    }
}
