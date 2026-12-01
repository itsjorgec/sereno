// BackupDocument — "Export everything…" as one JSON file (ADR 0029 §2, DESIGN §10 Settings › Advanced).
//
// `{ format: "sereno.backup", format_version: 2, exported_at, app_version, flows: [FlowDocument],
//    dashboards: [DashboardDocument], settings: {non-secret keys}, credentials: [{name, kind, note}],
//    tables: [{name, columns, rows}] }`.
// Version 2 (D-127, ADR 0029 note 2026-11-15) added `dashboards`; a version 1 file has none and still reads, with
// `dashboards` empty. Version 5 (ADR 0041 open question 4) added `homes: [{ ref, name }]`, `flow_homes` and
// `dashboard_homes` (one home ref or `null` per Flow and per dashboard, in the same order): names only, never a
// HomeKit id, which differs on another Mac; a restore maps each ref by name (``homeMapping(to:)``). Pure data: Keychain
// values and run history never appear (ADR 0019). Restoring arrives in a
// later slice; Import… recognises a backup by its `format` and says so.
import FlowEngine
import Foundation

/// Every Flow and dashboard, the non-secret settings, credential metadata and the `user_*` tables (ADR 0029 §2).
public struct BackupDocument: Sendable, Hashable, Codable {
    /// `format` of every backup.
    public static let formatIdentifier = "sereno.backup"
    /// `format_version` this build writes; readers accept `1...formatVersion`. Version 2 added `dashboards`, 3
    /// `capability_aliases`, 4 `approval_channels` (ADR 0040 §9), 5 `homes`, `flow_homes` and `dashboard_homes`
    /// (ADR 0041). `pending_approvals` is never written.
    public static let formatVersion = 5

    /// Must equal ``formatIdentifier``; checked by ``decode(_:)``.
    public var format: String
    /// Checked by ``decode(_:)``.
    public var formatVersion: Int
    /// Encoded as an ISO-8601 string by ``encode(_:)``.
    public var exportedAt: Date
    public var appVersion: String
    public var flows: [FlowDocument]
    /// Every stored dashboard, each in its own `sereno.dashboard` envelope (version 2; empty for a version 1 file).
    public var dashboards: [DashboardDocument]
    /// Version 3 (ADR 0037 §6); absent in versions 1 and 2. Writable is never carried (ignored on read).
    public var capabilityAliases: [CapabilityAliasesDocument.Alias]
    /// Version 4 (ADR 0040 §9); absent in versions 1 to 3. Names and ids only, never a token or signing secret.
    public var approvalChannels: [ApprovalChannelEntry]
    /// Version 5 (ADR 0041): the homes the Flows and dashboards belong to, each under a ref local to this file.
    public var homes: [HomeEntry]
    /// Version 5: the home ref of each entry of ``flows``, in the same order; `nil` for a Flow without a home.
    /// Empty in older versions.
    public var flowHomes: [String?]
    /// Version 5: the home ref of each entry of ``dashboards``, in the same order; `nil` for an All-homes one.
    /// Empty in older versions.
    public var dashboardHomes: [String?]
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
        dashboards: [DashboardDocument] = [],
        capabilityAliases: [CapabilityAliasesDocument.Alias] = [],
        approvalChannels: [ApprovalChannelEntry] = [],
        homes: [HomeEntry] = [],
        flowHomes: [String?] = [],
        dashboardHomes: [String?] = [],
        settings: [String: JSONValue] = [:],
        credentials: [CredentialEntry] = [],
        tables: [TableEntry] = []
    ) {
        self.format = format
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.flows = flows
        self.dashboards = dashboards
        self.capabilityAliases = capabilityAliases
        self.approvalChannels = approvalChannels
        self.homes = homes
        self.flowHomes = flowHomes
        self.dashboardHomes = dashboardHomes
        self.settings = settings
        self.credentials = credentials
        self.tables = tables
    }

    enum CodingKeys: String, CodingKey {
        case format
        case formatVersion = "format_version"
        case exportedAt = "exported_at"
        case appVersion = "app_version"
        case flows, dashboards, settings, credentials, tables
        case capabilityAliases = "capability_aliases"
        case approvalChannels = "approval_channels"
        case homes
        case flowHomes = "flow_homes"
        case dashboardHomes = "dashboard_homes"
    }

    /// `dashboards` is optional on read, so a version 1 backup (which has none) decodes with an empty list.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(String.self, forKey: .format)
        formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        exportedAt = try container.decode(Date.self, forKey: .exportedAt)
        appVersion = try container.decode(String.self, forKey: .appVersion)
        flows = try container.decode([FlowDocument].self, forKey: .flows)
        dashboards = try container.decodeIfPresent([DashboardDocument].self, forKey: .dashboards) ?? []
        capabilityAliases = try container.decodeIfPresent(
            [CapabilityAliasesDocument.Alias].self, forKey: .capabilityAliases
        ) ?? []
        approvalChannels = try container.decodeIfPresent([ApprovalChannelEntry].self, forKey: .approvalChannels) ?? []
        homes = try container.decodeIfPresent([HomeEntry].self, forKey: .homes) ?? []
        flowHomes = try container.decodeIfPresent([String?].self, forKey: .flowHomes) ?? []
        dashboardHomes = try container.decodeIfPresent([String?].self, forKey: .dashboardHomes) ?? []
        settings = try container.decode([String: JSONValue].self, forKey: .settings)
        credentials = try container.decode([CredentialEntry].self, forKey: .credentials)
        tables = try container.decode([TableEntry].self, forKey: .tables)
    }
}

// MARK: - Entries

public extension BackupDocument {
    /// One home of a version 5 backup (ADR 0041 open question 4): a ref the file's `flow_homes` and
    /// `dashboard_homes` point at (`home_1`, `home_2`, …) and the home's name. Never the HomeKit id.
    struct HomeEntry: Sendable, Hashable, Codable {
        public var ref: String
        public var name: String

        public init(ref: String, name: String) {
            self.ref = ref
            self.name = name
        }
    }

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

    /// One row of `approval_channels` (ADR 0040 §4, §9). `config` carries what the channel row's own `config` JSON
    /// holds: channel ids, user ids, a public key and **credential names** (`bot_token`, `signing_secret`,
    /// `app_secret`), never a token value, which stays in the Keychain (ADR 0019). FlowStore feeds one entry per
    /// row (including the seeded `mac` row); `pending_approvals` has no document form.
    struct ApprovalChannelEntry: Sendable, Hashable, Codable {
        public var slug: String
        /// `mac`, `slack`, `discord` or `teams`.
        public var kind: String
        public var name: String
        public var enabled: Bool
        public var config: [String: JSONValue]

        public init(slug: String, kind: String, name: String, enabled: Bool = true, config: [String: JSONValue] = [:]) {
            self.slug = slug
            self.kind = kind
            self.name = name
            self.enabled = enabled
            self.config = config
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
    /// `.unsupportedVersion` outside `1...formatVersion`, `.malformedJSON` for anything else, a nested dashboard
    /// with another `format` or a newer version included (a nested Flow's `FlowFormatError` is rethrown as is).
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
        try checkHomeRefs(document)
        for (index, dashboard) in document.dashboards.enumerated() {
            guard dashboard.format == DashboardDocument.formatIdentifier,
                  (1 ... DashboardDocument.formatVersion).contains(dashboard.formatVersion)
            else {
                throw BackupDocumentError.malformedJSON(
                    "dashboards[\(index)] is not a \(DashboardDocument.formatIdentifier) document this build reads."
                )
            }
        }
        return document
    }

    /// The version 5 home sections agree with each other: refs are unique, `flow_homes` and `dashboard_homes` are
    /// empty or as long as `flows` and `dashboards`, and every ref they name is in `homes`.
    private static func checkHomeRefs(_ document: BackupDocument) throws {
        let refs = document.homes.map(\.ref)
        guard Set(refs).count == refs.count else {
            throw BackupDocumentError.malformedJSON("homes has a ref twice.")
        }
        let known = Set(refs)
        for (key, list, count) in [
            ("flow_homes", document.flowHomes, document.flows.count),
            ("dashboard_homes", document.dashboardHomes, document.dashboards.count),
        ] {
            guard list.isEmpty || list.count == count else {
                throw BackupDocumentError.malformedJSON("\(key) has \(list.count) entries for \(count).")
            }
            if let unknown = list.compactMap(\.self).first(where: { !known.contains($0) }) {
                throw BackupDocumentError.malformedJSON("\(key) names the home ref \"\(unknown)\", which homes lacks.")
            }
        }
    }

    /// Pretty, sorted-key JSON with ISO-8601 dates and a trailing newline (like `FlowFormat.encode`).
    static func encode(_ document: BackupDocument) throws -> Data {
        var data = try JSONCoding.encoder.encode(document)
        data.append(UInt8(ascii: "\n"))
        return data
    }
}

// MARK: - Homes

public extension BackupDocument {
    /// Refs for `homes` in the order given (`home_1`, `home_2`, …), as a producer writes them.
    static func homeRef(at index: Int) -> String {
        "home_\(index + 1)"
    }

    /// Each ref of ``homes`` mapped to the one local home with exactly its name (ADR 0041 open question 4, H10).
    /// A ref whose name matches no local home, or more than one, is left out: a restored Flow under it gets no
    /// home (the assignment pass places it), a dashboard under it is All homes.
    func homeMapping(to localHomes: [(id: HomeID, name: String)]) -> [String: HomeID] {
        var byName: [String: [HomeID]] = [:]
        for home in localHomes {
            byName[home.name, default: []].append(home.id)
        }
        var mapping: [String: HomeID] = [:]
        for entry in homes {
            if let ids = byName[entry.name], ids.count == 1 {
                mapping[entry.ref] = ids[0]
            }
        }
        return mapping
    }

    /// The local home of `flows[index]` under `mapping` (``homeMapping(to:)``); `nil` without one.
    func flowHome(at index: Int, mapping: [String: HomeID]) -> HomeID? {
        guard flowHomes.indices.contains(index), let ref = flowHomes[index] else { return nil }
        return mapping[ref]
    }

    /// The local home of `dashboards[index]` under `mapping`; `nil` (All homes) without one.
    func dashboardHome(at index: Int, mapping: [String: HomeID]) -> HomeID? {
        guard dashboardHomes.indices.contains(index), let ref = dashboardHomes[index] else { return nil }
        return mapping[ref]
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
