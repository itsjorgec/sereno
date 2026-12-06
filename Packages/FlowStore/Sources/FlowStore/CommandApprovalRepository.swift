// CommandApprovalRepository — `command_approvals` over SQLite (ADR 0042 §7, §8; migration v014).
import FlowEngine
import Foundation
import GRDB

/// An approval write the store refused before SQLite saw it.
public enum CommandApprovalStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The approved file is larger than a command file may be (ADR 0042 §4).
    case contentTooLarge(bytes: Int)

    public var description: String {
        switch self {
        case let .contentTooLarge(bytes):
            "The approved script is \(bytes) bytes; a script can be at most 256 KB."
        }
    }
}

/// FlowEngine's `CommandApprovalStore` over the app database: one row per command slug. The store keeps the rows
/// as written; FlowServices computes and verifies the MAC (a row whose MAC does not verify is "Needs approval").
///
/// `approved_at` is stored as `CommandApprovalRecord.timestampText` (whole seconds, UTC), the text the MAC covers.
/// A row whose `approved_at` does not read back is skipped (it could never verify), never a thrown error, so one
/// hand-edited row cannot break the Commands pane. Approval records are per Mac: never in an export, a backup or
/// diagnostics, and refused by query mode (an engine table, ADR 0042 §7, §8).
extension AppDatabase: CommandApprovalStore {
    /// Every approval, by slug.
    public func commandApprovals() async throws -> [CommandApprovalRecord] {
        try await read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM command_approvals ORDER BY slug")
                .compactMap(Self.commandApproval(from:))
        }
    }

    /// The approval of `slug`, or `nil`.
    public func commandApproval(slug: String) async throws -> CommandApprovalRecord? {
        try await read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM command_approvals WHERE slug = ?", arguments: [slug])
                .flatMap(Self.commandApproval(from:))
        }
    }

    /// Inserts `record`, replacing any approval of the same slug (one approval per command, ADR 0042 §7).
    ///
    /// - Throws: ``CommandApprovalStoreError/contentTooLarge(bytes:)`` over 256 KiB.
    public func saveCommandApproval(_ record: CommandApprovalRecord) async throws {
        guard record.content.count <= V014CommandApprovals.maxContentBytes else {
            throw CommandApprovalStoreError.contentTooLarge(bytes: record.content.count)
        }
        try await write { db in
            try db.execute(
                sql: """
                INSERT INTO command_approvals (slug, sha256, approved_at, content, mac) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (slug) DO UPDATE SET
                    sha256 = excluded.sha256, approved_at = excluded.approved_at,
                    content = excluded.content, mac = excluded.mac
                """,
                arguments: [
                    record.slug, record.sha256, CommandApprovalRecord.timestampText(record.approvedAt),
                    record.content, record.mac,
                ]
            )
        }
    }

    /// Removes the approval of `slug`; nothing happens when there is none.
    public func revokeCommandApproval(slug: String) async throws {
        try await write { db in
            try db.execute(sql: "DELETE FROM command_approvals WHERE slug = ?", arguments: [slug])
        }
    }

    /// The number of stored approvals (for a count-only diagnostics line, if one is wanted).
    public func commandApprovalCount() async throws -> Int {
        try await read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM command_approvals") ?? 0
        }
    }

    private static func commandApproval(from row: Row) -> CommandApprovalRecord? {
        let text: String = row["approved_at"]
        guard let approvedAt = try? Date.ISO8601FormatStyle(timeZone: .gmt).parse(text) else { return nil }
        let content: Data = row["content"]
        return CommandApprovalRecord(
            slug: row["slug"], sha256: row["sha256"], approvedAt: approvedAt, content: content, mac: row["mac"]
        )
    }
}
