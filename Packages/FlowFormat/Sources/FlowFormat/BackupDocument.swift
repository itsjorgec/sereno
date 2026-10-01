// BackupDocument — "Export everything…" as one JSON file (ADR 0029 §2, DESIGN §10 Settings › Advanced).
//
// `{ format: "sereno.backup", format_version: 1, exported_at, app_version, flows: [FlowDocument],
//    settings: {non-secret keys}, credentials: [{name, kind, note}], tables: [{name, columns, rows}] }`.
// Pure data: Keychain values and run history never appear (ADR 0019). Restoring arrives in a later slice;
// Import… recognises a backup by its `format` and says so.
import FlowEngine
import Foundation

/// Every Flow, the non-secret settings, credential metadata and the `user_*` tables (ADR 0029 §2).
public struct BackupDocument: Sendable, Hashable, Codable {
    /// `format` of every backup.
    public static let formatIdentifier = "sereno.backup"
    /// `format_version` this build writes; readers accept `1...formatVersion`.
    public static let formatVersion = 1

    /// Must equal ``formatIdentifier``; checked by ``decode(_:)``.
    public var format: String
    /// Checked by ``decode(_:)``.
    public var formatVersion: Int
    /// Encoded as an ISO-8601 string by ``encode(_:)``.
    public var exportedAt: Date
    public var appVersion: String
    public var flows: [FlowDocument]
    /// `settings` rows by key; location and anything secret are left out by the producer.
    public var settings: [String: JSONValue]
    public var credentials: [CredentialEntry]
    public var tables: [TableEntry]

    public init(
        format: String = BackupDocument.formatIdentifier,
        formatVersion: Int = BackupDocument.formatVersion,
        exportedAt: Date,
        appVersion: String,
        flows: [FlowDocument] = [],
        settings: [String: JSONValue] = [:],
        credentials: [CredentialEntry] = [],
        tables: [TableEntry] = []
    ) {
        self.format = format
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.flows = flows
        self.settings = settings
        self.credentials = credentials
        self.tables = tables
    }

    enum CodingKeys: String, CodingKey {
        case format
        case formatVersion = "format_version"
        case exportedAt = "exported_at"
        case appVersion = "app_version"
        case flows, settings, credentials, tables
    }
}

// MARK: - Entries

public extension BackupDocument {
    /// A credential's metadata — never its value, which stays in the Keychain (ADR 0019).
    struct CredentialEntry: Sendable, Hashable, Codable {
        public var name: String
        /// `CredentialKind` raw value (`api_key`, `bearer`, `basic`, `custom`, …).
        public var kind: String
        public var note: String?

        public init(name: String, kind: String, note: String? = nil) {
            self.name = name
            self.kind = kind
            self.note = note
        }
    }

    /// One `user_*` table: its declared columns and every row as exported by the Data tab
    /// (`{ id, created_at, updated_at, data }`).
    struct TableEntry: Sendable, Hashable, Codable {
        public var name: String
        public var columns: [ColumnEntry]
        public var rows: [JSONValue]

        public init(name: String, columns: [ColumnEntry] = [], rows: [JSONValue] = []) {
            self.name = name
            self.columns = columns
            self.rows = rows
        }
    }

    /// A declared (generated) column: its name and `ColumnType` raw value.
    struct ColumnEntry: Sendable, Hashable, Codable {
        public var name: String
        public var type: String

        public init(name: String, type: String) {
            self.name = name
            self.type = type
        }
    }
}

// MARK: - Codec

/// What can go wrong reading a backup (mirrors `FlowFormatError`'s envelope cases).
public enum BackupDocumentError: Error, Sendable, Hashable, CustomStringConvertible {
    case wrongFormat(found: String)
    case unsupportedVersion(found: Int)
    case malformedJSON(String)

    public var description: String {
        switch self {
        case let .wrongFormat(found):
            "Expected \"format\": \"\(BackupDocument.formatIdentifier)\", found \"\(found)\"."
        case let .unsupportedVersion(found):
            "Unsupported backup format_version \(found); "
                + "this build reads versions 1...\(BackupDocument.formatVersion)."
        case let .malformedJSON(message):
            "Malformed backup: \(message)"
        }
    }
}

public extension BackupDocument {
    /// Decodes a backup and checks its envelope: `.wrongFormat` when `format` is not ``formatIdentifier``,
    /// `.unsupportedVersion` outside `1...formatVersion`, `.malformedJSON` for anything else (a nested Flow's
    /// `FlowFormatError` is rethrown as is).
    static func decode(_ data: Data) throws -> BackupDocument {
        let document: BackupDocument
        do {
            document = try JSONCoding.decoder.decode(BackupDocument.self, from: data)
        } catch let error as FlowFormatError {
            throw error
        } catch {
            throw BackupDocumentError.malformedJSON(String(describing: error))
        }
        guard document.format == formatIdentifier else {
            throw BackupDocumentError.wrongFormat(found: document.format)
        }
        guard (1 ... formatVersion).contains(document.formatVersion) else {
            throw BackupDocumentError.unsupportedVersion(found: document.formatVersion)
        }
        return document
    }

    /// Pretty, sorted-key JSON with ISO-8601 dates and a trailing newline (like `FlowFormat.encode`).
    static func encode(_ document: BackupDocument) throws -> Data {
        var data = try JSONCoding.encoder.encode(document)
        data.append(UInt8(ascii: "\n"))
        return data
    }
}

/// The coders backups and diagnostics share: sorted keys, pretty printing, unescaped slashes, ISO-8601 dates.
public enum JSONCoding {
    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
