// CommandApprovalsTests — the approval MAC and the approve / revoke flow (ADR 0042 §7, §8): a hand-edited row or a
// wrong key reads "Needs approval", approval re-checks the hash, the key is created once, the runtime fails closed
// without the real store.

import FlowEngine
@testable import FlowServices
import Foundation
import Testing

@Suite("Command approvals (ADR 0042 §7, §8)", .timeLimit(.minutes(1)))
struct CommandApprovalsTests {
    @Test("approve stores a MACed record with the content; the row reads Ready")
    func approveStores() async throws {
        let harness = CommandHarness()
        try await harness.approve(FakeCommandHost.hello)
        let record = try #require(await harness.store.commandApproval(slug: "hello"))
        #expect(record.sha256 == FakeCommandHost.hello.sha256)
        #expect(record.content == FakeCommandHost.hello.contents)
        #expect(record.mac.count == 64)
        #expect(await harness.keys.approvalKey()?.count == 32)
        #expect(await harness.catalog.snapshot().status(of: "hello") == .ready)
        #expect(await harness.catalog.approvedContent("hello") == FakeCommandHost.hello.contents)
    }

    @Test("a hand-edited record (hash swapped to another file's) reads Needs approval")
    func tamperedRecord() async throws {
        let harness = CommandHarness([FakeCommandHost.hello, FakeCommandHost.greet])
        try await harness.approve(FakeCommandHost.hello)
        var forged = try #require(await harness.store.commandApproval(slug: "hello"))
        forged.slug = "greet"
        forged.sha256 = try #require(FakeCommandHost.greet.sha256)
        await harness.store.saveCommandApproval(forged)
        let snapshot = await harness.catalog.snapshot()
        #expect(snapshot.status(of: "greet") == .needsApproval)
        #expect(snapshot.command("greet")?.approval == nil)
        #expect(await harness.error(["command": "greet", "params": ["room": "Hall"]])?.code == "command_not_approved")
        #expect(await harness.catalog.approvedContent("greet") == nil)
    }

    @Test("an edited approved_at or a garbage MAC breaks the record")
    func editedFields() async throws {
        let harness = CommandHarness()
        try await harness.approve(FakeCommandHost.hello)
        let good = try #require(await harness.store.commandApproval(slug: "hello"))
        var later = good
        later.approvedAt = good.approvedAt.addingTimeInterval(60)
        await harness.store.saveCommandApproval(later)
        #expect(await harness.catalog.snapshot().status(of: "hello") == .needsApproval)
        var garbage = good
        garbage.mac = "not hex"
        await harness.store.saveCommandApproval(garbage)
        #expect(await harness.catalog.snapshot().status(of: "hello") == .needsApproval)
        await harness.store.saveCommandApproval(good)
        #expect(await harness.catalog.snapshot().status(of: "hello") == .ready)
    }

    @Test("a record MACed with another key reads Needs approval; no key at all too")
    func wrongKey() async throws {
        let first = CommandHarness()
        try await first.approve(FakeCommandHost.hello)
        let record = try #require(await first.store.commandApproval(slug: "hello"))

        let other = CommandHarness()
        await other.keys.setApprovalKey(Data(repeating: 7, count: 32))
        await other.store.saveCommandApproval(record)
        await other.catalog.attach(other.store)
        #expect(await other.catalog.snapshot().status(of: "hello") == .needsApproval)

        let keyless = CommandHarness()
        await keyless.store.saveCommandApproval(record)
        await keyless.catalog.attach(keyless.store)
        #expect(await keyless.catalog.snapshot().status(of: "hello") == .needsApproval)
        #expect(await keyless.keys.approvalKey() == nil)
    }

    @Test("approval content that does not hash to the approved SHA-256 is not offered for the diff")
    func contentMustMatch() async throws {
        let harness = CommandHarness()
        try await harness.approve(FakeCommandHost.hello)
        var record = try #require(await harness.store.commandApproval(slug: "hello"))
        record.content = Data("something else".utf8)
        await harness.store.saveCommandApproval(record)
        #expect(await harness.catalog.approvedContent("hello") == nil)
    }

    @Test("approve refuses a moved hash, a missing file and an invalid header; the key is made once")
    func approveRefusals() async throws {
        let invalid = FakeCommandHost.script("broken", "#!/usr/bin/env zsh\n# sereno: name = Broken\n")
        let harness = CommandHarness([FakeCommandHost.hello, invalid])
        await harness.catalog.attach(harness.store)
        #expect(try await harness.catalog.approve(slug: "hello", sha256: String(repeating: "0", count: 64))
            == .fileChanged)
        #expect(try await harness.catalog.approve(slug: "nothing", sha256: "x") == .notFound)
        let outcome = try await harness.catalog.approve(slug: "broken", sha256: #require(invalid.sha256))
        guard case .notApprovable(.invalid) = outcome else {
            Issue.record("expected notApprovable, got \(outcome)")
            return
        }
        #expect(await harness.store.commandApprovals().isEmpty)
        try await harness.approve(FakeCommandHost.hello)
        let key = await harness.keys.approvalKey()
        try await harness.approve(FakeCommandHost.hello)
        #expect(await harness.keys.approvalKey() == key)
    }

    @Test("revoke removes the approval; a detached store fails closed")
    func revokeAndDetach() async throws {
        let harness = CommandHarness()
        try await harness.approve(FakeCommandHost.hello)
        try await harness.catalog.revoke(slug: "hello")
        #expect(await harness.catalog.snapshot().status(of: "hello") == .needsApproval)
        try await harness.approve(FakeCommandHost.hello)
        await harness.catalog.attach(nil)
        #expect(await harness.catalog.snapshot().status(of: "hello") == .needsApproval)
        #expect(await harness.error(["command": "hello"])?.code == "command_not_approved")
        await #expect(throws: CommandApprovalStoreError.unavailable) {
            _ = try await harness.catalog.approve(slug: "hello", sha256: #require(FakeCommandHost.hello.sha256))
        }
        #expect(await harness.keys.approvalKey() != nil)
    }
}
