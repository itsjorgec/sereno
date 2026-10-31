// DashboardDocument — one dashboard as a `sereno.dashboard` JSON file (ADR 0031 §2).
//
// `{ format: "sereno.dashboard", format_version: 1, exported_at, app_version, dashboard }`, encoded and checked
// like `BackupDocument`.
//
// There is deliberately no redaction pass (unlike backups and diagnostics, ADR 0029 §3). The document holds
// titles, grid layout and the user's own SQL text. No field can carry a credential: SQL never reaches the
// Keychain, `StoreExecutor` refuses `$credential:` placeholders, and a panel's query results are not part of
// the document, so no row can contain one either.
import FlowEngine
import Foundation

/// One dashboard wrapped in the shared export envelope (ADR 0031 §2).
public struct DashboardDocument: Sendable, Hashable, Codable {
    /// `format` of every dashboard export.
    public static let formatIdentifier = "sereno.dashboard"
    /// `format_version` this build writes; readers accept `1...formatVersion`.
    public static let formatVersion = 1

    /// Must equal ``formatIdentifier``; checked by ``decode(_:)``.
    public var format: String
    /// Checked by ``decode(_:)``.
    public var formatVersion: Int
    /// Encoded as an ISO-8601 string by ``encode(_:)``.
    public var exportedAt: Date
    public var appVersion: String
    public var dashboard: Dashboard

    public init(
        format: String = DashboardDocument.formatIdentifier,
        formatVersion: Int = DashboardDocument.formatVersion,
        exportedAt: Date,
        appVersion: String,
        dashboard: Dashboard
    ) {
        self.format = format
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.dashboard = dashboard
    }

    /// A current-version document for `dashboard`.
    public static func make(dashboard: Dashboard, appVersion: String, exportedAt: Date = Date()) -> DashboardDocument {
        DashboardDocument(exportedAt: exportedAt, appVersion: appVersion, dashboard: dashboard)
    }

    enum CodingKeys: String, CodingKey {
        case format
        case formatVersion = "format_version"
        case exportedAt = "exported_at"
        case appVersion = "app_version"
        case dashboard
    }
}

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
