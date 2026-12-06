// DiagnosticsReport — "Export diagnostics…" as one JSON file a user can read before sending it (PRD §5.2,
// ADR 0029 §3): app, system, runtime status, settings (location reduced to set/unset), every Flow with symbolic
// device refs, the device list, the last 50 run summaries without payloads, the device log's size (numbers
// only), and this process's `sereno.*` log.

import FlowEngine
import FlowFormat
import Foundation

/// The `sereno.diagnostics` v1 document (ADR 0029 §3). Built by `AppRuntime.diagnosticsReport(app:)`, which
/// passes every free-text field through `SecretRedactor` before returning it.
public struct DiagnosticsReport: Sendable, Hashable, Codable {
    public static let formatIdentifier = "sereno.diagnostics"
    public static let formatVersion = 1

    public var format: String = DiagnosticsReport.formatIdentifier
    public var formatVersion: Int = DiagnosticsReport.formatVersion
    public var generatedAt: Date
    public var app: AppInfo
    public var system: SystemInfo
    public var runtime: RuntimeStatusReport
    /// Every stored `settings` key the app knows, except `location.*`, which becomes `"location": "set"|"unset"`.
    public var settings: [String: JSONValue]
    public var flows: [FlowDocument]
    public var devices: [DeviceSummary]
    public var runs: [RunSummary]
    /// Size and span of the device event log, numbers and dates only (ADR 0030 §5); `nil` while stopped or when
    /// the log could not be read.
    public var deviceLog: DeviceLogSummary?
    /// Run Command counts (ADR 0042 §6): never a slug, header, hash or output; `nil` while stopped.
    public var commands: CommandsSummary?
    public var log: [LogEntry]
    /// Why the log is empty, when `OSLogStore` could not be read.
    public var logCollectionError: String?
    /// Sections that could not be built, one line each; those sections are empty.
    public var errors: [String]

    public init(
        generatedAt: Date,
        app: AppInfo,
        system: SystemInfo,
        runtime: RuntimeStatusReport,
        settings: [String: JSONValue] = [:],
        flows: [FlowDocument] = [],
        devices: [DeviceSummary] = [],
        runs: [RunSummary] = [],
        deviceLog: DeviceLogSummary? = nil,
        commands: CommandsSummary? = nil,
        log: [LogEntry] = [],
        logCollectionError: String? = nil,
        errors: [String] = []
    ) {
        self.generatedAt = generatedAt
        self.app = app
        self.system = system
        self.runtime = runtime
        self.settings = settings
        self.flows = flows
        self.devices = devices
        self.runs = runs
        self.deviceLog = deviceLog
        self.commands = commands
        self.log = log
        self.logCollectionError = logCollectionError
        self.errors = errors
    }

    enum CodingKeys: String, CodingKey {
        case format, app, system, runtime, settings, flows, devices, runs, log, errors, commands
        case formatVersion = "format_version"
        case generatedAt = "generated_at"
        case deviceLog = "device_log"
        case logCollectionError = "log_collection_error"
    }

    /// Pretty, sorted-key JSON with millisecond ISO-8601 dates (log lines need the fraction to keep their
    /// order readable), trailing newline.
    public func encoded() throws -> Data {
        let encoder = JSONCoding.encoder
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Self.dateStyle))
        }
        var data = try encoder.encode(self)
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// Reads a report back (tests, a future "open diagnostics" view); accepts dates with or without a fraction.
    public static func decode(_ data: Data) throws -> DiagnosticsReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? Date(text, strategy: dateStyle) ?? Date(text, strategy: .iso8601) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO-8601 date: \(text)")
        }
        return try decoder.decode(DiagnosticsReport.self, from: data)
    }

    static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}

public extension DiagnosticsReport {
    /// One hub device; never its state values.
    struct DeviceSummary: Sendable, Hashable, Codable {
        public var id: String
        public var name: String
        public var room: String?
        public var type: String
        public var capabilities: [String]
        public var reachable: Bool
        public var lastSeen: Date?

        public init(
            id: String, name: String, room: String?, type: String, capabilities: [String], reachable: Bool,
            lastSeen: Date?
        ) {
            self.id = id
            self.name = name
            self.room = room
            self.type = type
            self.capabilities = capabilities
            self.reachable = reachable
            self.lastSeen = lastSeen
        }

        enum CodingKeys: String, CodingKey {
            case id, name, room, type, capabilities, reachable
            case lastSeen = "last_seen"
        }
    }

    /// One run without its payloads (ADR 0029 §3).
    struct RunSummary: Sendable, Hashable, Codable {
        public var id: String
        public var flowSlug: String
        public var status: String
        public var startedAt: Date
        public var finishedAt: Date?
        public var durationMs: Int?
        public var triggerActionSlug: String?
        public var errorCode: String?
        public var errorMessage: String?

        public init(
            id: String, flowSlug: String, status: String, startedAt: Date, finishedAt: Date?, durationMs: Int?,
            triggerActionSlug: String?, errorCode: String?, errorMessage: String?
        ) {
            self.id = id
            self.flowSlug = flowSlug
            self.status = status
            self.startedAt = startedAt
            self.finishedAt = finishedAt
            self.durationMs = durationMs
            self.triggerActionSlug = triggerActionSlug
            self.errorCode = errorCode
            self.errorMessage = errorMessage
        }

        enum CodingKeys: String, CodingKey {
            case id, status
            case flowSlug = "flow_slug"
            case startedAt = "started_at"
            case finishedAt = "finished_at"
            case durationMs = "duration_ms"
            case triggerActionSlug = "trigger_action_slug"
            case errorCode = "error_code"
            case errorMessage = "error_message"
        }
    }

    /// The device event log as numbers (ADR 0030 §5, ADR 0029): never a row, a device name or a value.
    struct DeviceLogSummary: Sendable, Hashable, Codable {
        public var rows: Int
        /// The log's size measure (`DeviceLogStats.bytes`).
        public var bytes: Int
        /// Rows the recorder dropped since launch because a write failed.
        public var dropped: Int
        public var oldest: Date?
        public var newest: Date?
        /// `device_log.enabled`.
        public var enabled: Bool

        public init(rows: Int, bytes: Int, dropped: Int, oldest: Date?, newest: Date?, enabled: Bool) {
            self.rows = rows
            self.bytes = bytes
            self.dropped = dropped
            self.oldest = oldest
            self.newest = newest
            self.enabled = enabled
        }
    }

    /// The scripts folder as numbers (ADR 0042 §6): commands, ready, needing approval (or changed since), and runs
    /// and failures in the last 24 h of this session.
    struct CommandsSummary: Sendable, Hashable, Codable {
        /// The bridge loaded with the v6 members.
        public var available: Bool
        public var commands: Int
        public var ready: Int
        public var needingApproval: Int
        public var runs24h: Int
        public var failures24h: Int

        public init(available: Bool, commands: Int, ready: Int, needingApproval: Int, runs24h: Int, failures24h: Int) {
            self.available = available
            self.commands = commands
            self.ready = ready
            self.needingApproval = needingApproval
            self.runs24h = runs24h
            self.failures24h = failures24h
        }

        enum CodingKeys: String, CodingKey {
            case available, commands, ready
            case needingApproval = "needing_approval"
            case runs24h = "runs_24h"
            case failures24h = "failures_24h"
        }
    }

    /// One `os_log` line from this process (`OSLogStore(scope: .currentProcessIdentifier)`).
    struct LogEntry: Sendable, Hashable, Codable {
        public var date: Date
        /// `debug`, `info`, `notice`, `error`, `fault` or `undefined`.
        public var level: String
        public var subsystem: String
        public var category: String
        public var message: String

        public init(date: Date, level: String, subsystem: String, category: String, message: String) {
            self.date = date
            self.level = level
            self.subsystem = subsystem
            self.category = category
            self.message = message
        }
    }
}
