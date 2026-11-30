// ApprovalRepository+Repost — a fresh token for a question posted again (ADR 0040 §4(a): pending Mac approvals are
// re-posted at launch and on wake, and the store never held the old token, so the re-post carries a new one).
import Foundation
import GRDB

public extension ApprovalRepository {
    /// Replaces the token hash of the **pending** row `id` (the old token stops matching at once); returns whether
    /// a pending row was changed. A row that is no longer pending is left alone.
    ///
    /// - Throws: ``ApprovalRepositoryError/invalidTokenHash`` when `tokenHash` is not 32 bytes.
    @discardableResult
    func replaceTokenHash(id: UUID, with tokenHash: Data) async throws -> Bool {
        guard tokenHash.count == PendingApproval.tokenHashLength else { throw ApprovalRepositoryError.invalidTokenHash }
        return try await database.write { db in
            try db.execute(
                sql: "UPDATE pending_approvals SET token_hash = ? WHERE id = ? AND state = ?",
                arguments: [tokenHash, id.uuidString, PendingApproval.State.pending.rawValue]
            )
            return db.changesCount > 0
        }
    }
}
