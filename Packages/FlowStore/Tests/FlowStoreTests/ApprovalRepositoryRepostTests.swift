// ApprovalRepositoryRepostTests — a fresh token hash for a question posted again (ADR 0040 §4(a)).
import FlowEngine
@testable import FlowStore
import Foundation
import Testing

@Suite("Approval token replacement on re-post")
struct ApprovalRepositoryRepostTests {
    @Test("a pending row takes the new hash; the old one stops matching; a closed row is left alone")
    func replace() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        let row = fixture.pending(run, execution, seed: 1)
        try await fixture.approvals.insert(row)
        #expect(try await fixture.approvals.replaceTokenHash(id: row.id, with: ApprovalFixture.hash(2)))
        #expect(try await fixture.approvals.approval(tokenHash: ApprovalFixture.hash(1)) == nil)
        #expect(try await fixture.approvals.approval(tokenHash: ApprovalFixture.hash(2))?.id == row.id)
        _ = try await fixture.approvals.cancel(id: row.id, at: instant(1))
        #expect(try await !fixture.approvals.replaceTokenHash(id: row.id, with: ApprovalFixture.hash(3)))
        await #expect(throws: ApprovalRepositoryError.invalidTokenHash) {
            try await fixture.approvals.replaceTokenHash(id: row.id, with: Data([1, 2]))
        }
    }
}
