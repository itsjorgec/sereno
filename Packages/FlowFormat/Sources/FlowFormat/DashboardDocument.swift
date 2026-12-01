// DashboardDocument — one dashboard as a `sereno.dashboard` JSON file (ADR 0031 §2).
//
// `{ format: "sereno.dashboard", format_version: 2, exported_at, app_version, home_scope?, dashboard }`, encoded and
// checked like `BackupDocument`. Version 2 (ADR 0041 §9) added `home_scope`: whether the dashboard shows one home
// (`"home"`) or every home (`"all"`), never which home; version 1 files still read, with no scope.
//
// No field can carry a credential: the document holds titles, grid layout and the user's own SQL text; SQL never
// reaches the Keychain, `StoreExecutor` refuses `$credential:` placeholders, and a panel's query results are not part
// of the document, so no row can contain one either. The app still runs `SecretRedactor.redact(_:)` over every
// dashboard it exports, alone (File › Export…) or in a backup, so every exported document takes the same pass
// (D-127); for a dashboard the app wrote it changes nothing.
import FlowEngine
import Foundation

/// One dashboard wrapped in the shared export envelope (ADR 0031 §2).
public struct DashboardDocument: Sendable, Hashable, Codable {
    /// `format` of every dashboard export.
    public static let formatIdentifier = "sereno.dashboard"
    /// `format_version` this build writes; readers accept `1...formatVersion`. Version 2 added ``homeScope``.
    public static let formatVersion = 2

    /// Whether a dashboard shows one home or all of them (ADR 0041 §7, §9). The document never says which home:
    /// HomeKit ids differ between Macs and a home's name is user data, so the importer picks the home (the selected
    /// one for ``home``).
    public enum HomeScope: String, Sendable, Hashable, Codable, CaseIterable {
        /// Bound to one home: its panels' `:home` is that home's id.
        case home
        /// All homes: `:home` is `NULL`.
        case all
    }

    /// Must equal ``formatIdentifier``; checked by ``decode(_:)``.
    public var format: String
    /// Checked by ``decode(_:)``.
    public var formatVersion: Int
    /// Encoded as an ISO-8601 string by ``encode(_:)``.
    public var exportedAt: Date
    public var appVersion: String
    /// Version 2 (ADR 0041 §9); `nil` in a version 1 file, read as ``HomeScope/all`` (what every dashboard showed
    /// before homes). The decoded ``dashboard`` never has a `homeID`: the importer sets it from this scope.
    public var homeScope: HomeScope?
    public var dashboard: Dashboard

    public init(
        format: String = DashboardDocument.formatIdentifier,
        formatVersion: Int = DashboardDocument.formatVersion,
        exportedAt: Date,
        appVersion: String,
        homeScope: HomeScope? = nil,
        dashboard: Dashboard
    ) {
        self.format = format
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.homeScope = homeScope
        self.dashboard = dashboard
    }

    /// A current-version document for `dashboard`: ``HomeScope/home`` when it has a home, ``HomeScope/all``
    /// otherwise. The home's id is dropped from the value too, as the wire form never carries it, so a document
    /// equals its own decoded bytes.
    public static func make(dashboard: Dashboard, appVersion: String, exportedAt: Date = Date()) -> DashboardDocument {
        var portable = dashboard
        portable.homeID = nil
        return DashboardDocument(
            exportedAt: exportedAt, appVersion: appVersion, homeScope: dashboard.homeID == nil ? .all : .home,
            dashboard: portable
        )
    }

    /// The scope to import with: the written one, ``HomeScope/all`` when absent (a version 1 file).
    public var resolvedHomeScope: HomeScope {
        homeScope ?? .all
    }

    /// The dashboard to save when importing into a Mac whose selected home is `selectedHome`: a ``HomeScope/home``
    /// document goes to `selectedHome` (All homes when there is none), anything else to All homes.
    public func dashboard(selectedHome: HomeID?) -> Dashboard {
        var result = dashboard
        result.homeID = resolvedHomeScope == .home ? selectedHome : nil
        return result
    }

    enum CodingKeys: String, CodingKey {
        case format
        case formatVersion = "format_version"
        case exportedAt = "exported_at"
        case appVersion = "app_version"
        case homeScope = "home_scope"
        case dashboard
    }
}

/// ``DashboardDocument`` under a name FlowUI can reach: FlowUI's own `DashboardDocument` (the open dashboard's editor)
/// shadows this one there, and `FlowFormat.DashboardDocument` resolves to the `FlowFormat` enum, not the module.
public typealias DashboardExportDocument = DashboardDocument

// MARK: - Codec

/// What can go wrong reading a dashboard document. Mirrors `BackupDocumentError`; `FlowFormatError`'s messages
/// name `sereno.flow`, so they would mislead here.
public enum DashboardDocumentError: Error, Sendable, Hashable, CustomStringConvertible {
    case wrongFormat(found: String)
    case unsupportedVersion(found: Int)
    case malformedJSON(String)

    public var description: String {
        switch self {
        case let .wrongFormat(found):
            "Expected \"format\": \"\(DashboardDocument.formatIdentifier)\", found \"\(found)\"."
        case let .unsupportedVersion(found):
            "Unsupported dashboard format_version \(found); "
                + "this build reads versions 1...\(DashboardDocument.formatVersion)."
        case let .malformedJSON(message):
            "Malformed dashboard: \(message)"
        }
    }
}

public extension DashboardDocument {
    /// Decodes a dashboard document and checks its envelope: `.wrongFormat` when `format` is not
    /// ``formatIdentifier``, `.unsupportedVersion` outside `1...formatVersion` (checked before the body, so a
    /// newer file reports its version rather than a shape error), `.malformedJSON` for anything else.
    static func decode(_ data: Data) throws -> DashboardDocument {
        let envelope: Envelope
        do {
            envelope = try JSONCoding.decoder.decode(Envelope.self, from: data)
        } catch {
            throw DashboardDocumentError.malformedJSON(String(describing: error))
        }
        guard envelope.format == formatIdentifier else {
            throw DashboardDocumentError.wrongFormat(found: envelope.format)
        }
        guard (1 ... formatVersion).contains(envelope.formatVersion) else {
            throw DashboardDocumentError.unsupportedVersion(found: envelope.formatVersion)
        }
        do {
            return try JSONCoding.decoder.decode(DashboardDocument.self, from: data)
        } catch {
            throw DashboardDocumentError.malformedJSON(String(describing: error))
        }
    }

    /// Pretty, sorted-key JSON with ISO-8601 dates and a trailing newline (like `BackupDocument.encode`).
    static func encode(_ document: DashboardDocument) throws -> Data {
        var data = try JSONCoding.encoder.encode(document)
        data.append(UInt8(ascii: "\n"))
        return data
    }

    private struct Envelope: Decodable {
        var format: String
        var formatVersion: Int

        enum CodingKeys: String, CodingKey {
            case format
            case formatVersion = "format_version"
        }
    }
}

/// A dashboard's `time_range` (D-119, ADR 0031 §3 wave 2): `{"preset": "15m" | "30m" | "1h" | "24h" | "7d" | "30d" |
/// "60d" | "90d"}` or `{"from": "<StoreTimestamp>", "to": "<StoreTimestamp>"}` for Custom. Absent means
/// ``defaultRange`` (Last 24 h). `Dashboard.timeRange` stays an opaque `JSONValue` in FlowEngine; this is the one
/// reading of it, shared by the validator and the app.
public enum DashboardTimeRange: Sendable, Hashable {
    /// The picker's presets, in menu order.
    public enum Preset: String, Sendable, Hashable, CaseIterable {
        case last15Minutes = "15m"
        case last30Minutes = "30m"
        case lastHour = "1h"
        case last24Hours = "24h"
        case last7Days = "7d"
        case last30Days = "30d"
        case last60Days = "60d"
        case last90Days = "90d"

        /// The span the preset reaches back from now.
        public var seconds: TimeInterval {
            switch self {
            case .last15Minutes: 15 * 60
            case .last30Minutes: 30 * 60
            case .lastHour: 3600
            case .last24Hours: 86400
            case .last7Days: 7 * 86400
            case .last30Days: 30 * 86400
            case .last60Days: 60 * 86400
            case .last90Days: 90 * 86400
            }
        }
    }

    /// Moves with the clock: `to` is now, `from` is now less the span.
    case preset(Preset)
    /// Fixed instants, `from` before `to`, kept to the millisecond as `StoreTimestamp` stores them.
    case custom(from: Date, to: Date)

    /// What a dashboard without a stored range shows: Last 24 h.
    public static let defaultRange = DashboardTimeRange.preset(.last24Hours)

    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)
    private static let whole = Date.ISO8601FormatStyle(timeZone: .gmt)

    /// A custom range with both ends rounded to the millisecond; `nil` unless `from` is before `to`.
    public static func custom(between from: Date, and to: Date) -> DashboardTimeRange? {
        let (start, end) = (milliseconds(from), milliseconds(to))
        return start < end ? .custom(from: start, to: end) : nil
    }

    /// Reads a stored `time_range`; `nil` for any other shape (extra keys, an unknown preset, an unparsable or
    /// reversed custom range).
    public init?(json: JSONValue) {
        guard case let .object(object) = json else { return nil }
        if object.count == 1, case let .string(raw)? = object["preset"], let preset = Preset(rawValue: raw) {
            self = .preset(preset)
            return
        }
        guard object.count == 2, case let .string(fromText)? = object["from"], case let .string(toText)? = object["to"],
              let from = Self.date(fromText), let to = Self.date(toText),
              let range = Self.custom(between: from, and: to) else { return nil }
        self = range
    }

    /// The range a dashboard shows: the stored one, or ``defaultRange`` when absent or unreadable.
    public static func resolved(_ json: JSONValue?) -> DashboardTimeRange {
        json.flatMap(DashboardTimeRange.init(json:)) ?? defaultRange
    }

    /// The stored form.
    public var json: JSONValue {
        switch self {
        case let .preset(preset):
            .object(["preset": .string(preset.rawValue)])
        case let .custom(from, to):
            .object(["from": .string(from.formatted(Self.fractional)), "to": .string(to.formatted(Self.fractional))])
        }
    }

    /// An ISO-8601 instant with a zone, with or without fractional seconds (`StoreTimestamp` writes milliseconds
    /// and `Z`).
    static func date(_ text: String) -> Date? {
        guard let parsed = (try? fractional.parse(text)) ?? (try? whole.parse(text)) else { return nil }
        return milliseconds(parsed)
    }

    private static func milliseconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}
