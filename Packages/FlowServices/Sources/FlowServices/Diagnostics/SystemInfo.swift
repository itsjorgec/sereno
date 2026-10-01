// SystemInfo — the diagnostics `system` section (ADR 0029 §3): OS, machine, uptime, locale, time zone.

import Foundation

/// The machine the report was taken on. Nothing here identifies the user (no host name, no serial).
public struct SystemInfo: Sendable, Hashable, Codable {
    /// `ProcessInfo.operatingSystemVersionString`, e.g. `Version 26.1 (Build 25B78)`.
    public var macOSVersion: String
    /// `utsname.machine`, e.g. `arm64`.
    public var machine: String
    public var uptimeSeconds: Double
    /// `Locale.current.identifier`.
    public var locale: String
    /// `TimeZone.current.identifier`.
    public var timeZone: String

    public init(macOSVersion: String, machine: String, uptimeSeconds: Double, locale: String, timeZone: String) {
        self.macOSVersion = macOSVersion
        self.machine = machine
        self.uptimeSeconds = uptimeSeconds
        self.locale = locale
        self.timeZone = timeZone
    }

    /// This process's view of the machine.
    public static func current() -> SystemInfo {
        let process = ProcessInfo.processInfo
        return SystemInfo(
            macOSVersion: process.operatingSystemVersionString,
            machine: machineName(),
            uptimeSeconds: process.systemUptime.rounded(),
            locale: Locale.current.identifier,
            timeZone: TimeZone.current.identifier
        )
    }

    static func machineName() -> String {
        var info = utsname()
        guard uname(&info) == 0 else { return "unknown" }
        return withUnsafeBytes(of: &info.machine) { bytes in
            String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8) ?? "unknown"
        }
    }

    enum CodingKeys: String, CodingKey {
        case machine, locale
        case macOSVersion = "macos_version"
        case uptimeSeconds = "uptime_seconds"
        case timeZone = "time_zone"
    }
}
