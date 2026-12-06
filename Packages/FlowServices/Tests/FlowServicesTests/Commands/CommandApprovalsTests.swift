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

    // MARK: - Snapshot coalescing (security review 2026-12-06, L2)

    @Test("snapshots asked for during a scan share one later scan, which sees what changed after they asked")
    func snapshotsCoalesce() async {
        let harness = CommandHarness([FakeCommandHost.hello])
        await harness.catalog.attach(harness.store)
        let gate = Gate()
        await harness.host.setListGate(gate)
        let first = Task { await harness.catalog.snapshot() }
        await eventually("the first scan lists") { await harness.host.listCount == 1 }
        await harness.host.put(FakeCommandHost.greet)
        let burst = (0 ..< 10).map { _ in Task { await harness.catalog.snapshot() } }
        await eventually("the burst waits") { await harness.catalog.waitingCallers == 10 }
        await gate.open()
        #expect(await first.value.command("greet") == nil, "the first scan listed before greet existed")
        for task in burst {
            #expect(await task.value.command("greet") != nil)
        }
        #expect(await harness.host.listCount == 2)
        #expect(await harness.catalog.scanCount == 2)
        _ = await harness.catalog.snapshot()
        #expect(await harness.host.listCount == 3, "a quiet catalog scans again on the next call")
    }

    // MARK: - Key rotation on revoke (security review 2026-12-06, L1)

    @Test("a copy of a revoked record put back is not approved; the other approvals survive the rotation")
    func replayAfterRevoke() async throws {
        let harness = CommandHarness([FakeCommandHost.hello, FakeCommandHost.greet])
        try await harness.approve(FakeCommandHost.hello)
        try await harness.approve(FakeCommandHost.greet)
        let copy = try #require(await harness.store.commandApproval(slug: "hello"))
        let oldKey = await harness.keys.approvalKey()
        try await harness.catalog.revoke(slug: "hello")
        #expect(await harness.keys.approvalKey() != oldKey)
        await harness.store.saveCommandApproval(copy)
        let snapshot = await harness.catalog.snapshot()
        #expect(snapshot.status(of: "hello") == .needsApproval)
        #expect(snapshot.status(of: "greet") == .ready)
        #expect(await harness.error(["command": "hello"])?.code == "command_not_approved")
        #expect(await harness.error(["command": "greet", "params": ["room": "Hall"]]) == nil)
        let greet = try #require(await harness.store.commandApproval(slug: "greet"))
        #expect(greet.approvedAt == CommandApprovalRecord.wholeSeconds(greet.approvedAt))
        #expect(greet.content == FakeCommandHost.greet.contents)
    }

    @Test("the automatic revoke after command_changed_during_run rotates the key too")
    func replayAfterChangedDuringRun() async throws {
        let harness = CommandHarness([FakeCommandHost.hello, FakeCommandHost.greet])
        try await harness.approve(FakeCommandHost.hello)
        try await harness.approve(FakeCommandHost.greet)
        let copy = try #require(await harness.store.commandApproval(slug: "hello"))
        await harness.host.setResponse(FakeCommandHost.respond(
            .completed(ScriptExit(succeeded: true, identityChanged: true)), stdout: "{}"
        ))
        #expect(await harness.error(["command": "hello"])?.code == "command_changed_during_run")
        await harness.store.saveCommandApproval(copy)
        #expect(await harness.catalog.snapshot().status(of: "hello") == .needsApproval)
        #expect(await harness.catalog.snapshot().status(of: "greet") == .ready)
    }

    @Test("a remaining record that does not verify under the old key is dropped by the rotation")
    func rotationDropsForgeries() async throws {
        let harness = CommandHarness([FakeCommandHost.hello, FakeCommandHost.greet])
        try await harness.approve(FakeCommandHost.hello)
        try await harness.approve(FakeCommandHost.greet)
        var forged = try #require(await harness.store.commandApproval(slug: "greet"))
        forged.mac = String(repeating: "ab", count: 32)
        await harness.store.saveCommandApproval(forged)
        try await harness.catalog.revoke(slug: "hello")
        #expect(await harness.store.commandApprovals().isEmpty)
    }

    @Test("a rotation that cannot store the new key fails closed: nothing is approved, a later approve works")
    func rotationFailureFailsClosed() async throws {
        let keys = FlakyApprovalKeyStore()
        let host = FakeCommandHost([FakeCommandHost.hello, FakeCommandHost.greet])
        let store = InMemoryCommandApprovalStore()
        let catalog = CommandCatalog(host: host, keys: keys)
        await catalog.attach(store)
        for file in [FakeCommandHost.hello, FakeCommandHost.greet] {
            _ = try await catalog.approve(slug: file.name, sha256: #require(file.sha256))
        }
        let greetCopy = try #require(await store.commandApproval(slug: "greet"))
        await keys.failWrites(true)
        await #expect(throws: FlakyApprovalKeyStore.Failure.self) { try await catalog.revoke(slug: "hello") }
        #expect(await catalog.snapshot().status(of: "greet") == .needsApproval)
        await store.saveCommandApproval(greetCopy)
        #expect(await catalog.snapshot().status(of: "greet") == .needsApproval, "poisoned: even a once-valid row")
        await keys.failWrites(false)
        _ = try await catalog.approve(slug: "hello", sha256: #require(FakeCommandHost.hello.sha256))
        #expect(await catalog.snapshot().status(of: "hello") == .ready)
        #expect(await catalog.snapshot().status(of: "greet") == .needsApproval, "the old key was replaced")
    }
}

/// A key store whose writes can be made to fail (rotation failure).
actor FlakyApprovalKeyStore: CommandApprovalKeyStore {
    struct Failure: Error {}
    private var stored: Data?
    private var failing = false

    func failWrites(_ value: Bool) {
        failing = value
    }

    func approvalKey() -> Data? {
        stored
    }

    func setApprovalKey(_ key: Data) throws {
        if failing {
            throw Failure()
        }
        stored = key
    }
}
