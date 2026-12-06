// CommandApproval — the stored approval of one command and the store protocol FlowStore implements (ADR 0042 §7, §8).

import Foundation

/// One `command_approvals` row (ADR 0042 §8): the slug, the approved SHA-256, when, the approved bytes (for
/// "Review changes…") and the HMAC FlowServices' `CommandApprovals` computes with the Keychain key. Per Mac: never in
/// an export, a backup, diagnostics or MCP.
public struct CommandApprovalRecord: Sendable, Hashable {
    public var slug: String
    /// Lowercase hex.
    public var sha256: String
    /// Whole seconds (``wholeSeconds(_:)``), so the MAC input survives a store round trip.
    public var approvedAt: Date
    /// The approved file, at most 256 KiB.
    public var content: Data
    /// Lowercase hex HMAC-SHA256 over ``macMessage``.
    public var mac: String

    public init(slug: String, sha256: String, approvedAt: Date, content: Data, mac: String) {
        self.slug = slug
        self.sha256 = sha256
        self.approvedAt = approvedAt
        self.content = content
        self.mac = mac
    }

    /// The HMAC input: `"v1\n" + slug + "\n" + sha256 + "\n" + approved_at` (ADR 0042 §8), `approved_at` as
    /// ``timestampText(_:)``.
    public var macMessage: Data {
        Self.macMessage(slug: slug, sha256: sha256, approvedAt: approvedAt)
    }

    public static func macMessage(slug: String, sha256: String, approvedAt: Date) -> Data {
        Data(("v1\n" + slug + "\n" + sha256 + "\n" + timestampText(approvedAt)).utf8)
    }

    /// `2026-12-05T15:30:00Z`: UTC, whole seconds.
    public static func timestampText(_ date: Date) -> String {
        Date.ISO8601FormatStyle(timeZone: .gmt).format(wholeSeconds(date))
    }

    /// `date` truncated to whole seconds: what an approval stores as `approvedAt`.
    public static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}

/// Where approvals are kept: `CommandApprovalRepository` in FlowStore over `command_approvals`, an in-memory store in
/// tests (ADR 0042 §8). One record per slug; saving replaces it. The store does not check the MAC; FlowServices does.
public protocol CommandApprovalStore: Sendable {
    /// Every record, sorted by slug.
    func commandApprovals() async throws -> [CommandApprovalRecord]
    /// The record for `slug`, if any.
    func commandApproval(slug: String) async throws -> CommandApprovalRecord?
    /// Inserts or replaces the record for `record.slug`.
    func saveCommandApproval(_ record: CommandApprovalRecord) async throws
    /// Removes the record for `slug`; no error when there is none.
    func revokeCommandApproval(slug: String) async throws
}

/// A `CommandApprovalStore` in memory, for tests and previews.
public actor InMemoryCommandApprovalStore: CommandApprovalStore {
    private var records: [String: CommandApprovalRecord]

    public init(_ records: [CommandApprovalRecord] = []) {
        self.records = Dictionary(records.map { ($0.slug, $0) }, uniquingKeysWith: { _, last in last })
    }

    public func commandApprovals() -> [CommandApprovalRecord] {
        records.values.sorted { $0.slug < $1.slug }
    }

    public func commandApproval(slug: String) -> CommandApprovalRecord? {
        records[slug]
    }

    public func saveCommandApproval(_ record: CommandApprovalRecord) {
        records[record.slug] = record
    }

    public func revokeCommandApproval(slug: String) {
        records[slug] = nil
    }
}
