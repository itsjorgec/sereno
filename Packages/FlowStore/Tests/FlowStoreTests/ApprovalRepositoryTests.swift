import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// A saved Flow with one `waiting` run paused at an Approval execution, plus the approval repositories.
struct ApprovalFixture {
    let database: AppDatabase
    let flow: Flow
    let runs: RunRepository
    let approvals: ApprovalRepository

    static func make(database: AppDatabase? = nil) async throws -> ApprovalFixture {
        let database = try database ?? AppDatabase.inMemory()
        let flow = try await FlowRepository(database: database).save(SampleFlow.eveningMotionLights, at: instant())
        return ApprovalFixture(
            database: database, flow: flow, runs: RunRepository(database: database),
            approvals: ApprovalRepository(database: database)
        )
    }

    /// A `waiting` run with a succeeded trigger execution and a `waiting` execution under it.
    func waitingRun(at start: Double = 0, flowID: FlowID? = nil) async throws -> (Run, ActionExecution) {
        let run = Run(
            flowID: flowID ?? flow.id, flowVersion: flow.version, triggerActionID: SampleFlow.actionID(1),
            status: .running, startedAt: instant(start)
        )
        try await runs.recordRunStarted(run)
        let trigger = try ActionExecution(
            runID: run.id, actionID: #require(flow.action("motion_detected")).id, actionSlug: "motion_detected",
            actionType: .deviceEvent, status: .succeeded, input: ["n": 1], output: ["n": 1],
            startedAt: instant(start), finishedAt: instant(start + 0.001)
        )
        try await runs.recordExecutionStarted(trigger)
        let waiting = try ActionExecution(
            runID: run.id, actionID: #require(flow.action("after_sunset")).id, actionSlug: "after_sunset",
            actionType: .approval, parentExecutionID: trigger.id, port: .default, status: .waiting,
            input: ["n": 1], startedAt: instant(start + 0.002)
        )
        try await runs.recordExecutionFinished(waiting)
        var paused = run
        paused.status = .waiting
        try await runs.recordRunWaiting(paused)
        return (paused, waiting)
    }

    /// A pending row for `run`, its token hash `hash(seed)`, expiring `timeout` seconds after `start`.
    func pending(
        _ run: Run, _ execution: ActionExecution, seed: UInt8 = 1, start: Double = 0, timeout: Double = 600
    ) -> PendingApproval {
        PendingApproval(
            runID: run.id, executionID: execution.id, flowID: run.flowID, flowVersion: run.flowVersion,
            channelID: ApprovalChannelRecord.macChannelID, tokenHash: Self.hash(seed),
            requestedAt: instant(start), expiresAt: instant(start + timeout),
            onTimeout: .denied, responders: ["U0TEST1", "U0TEST2"],
            renderedTitle: "Was that you?", renderedBody: "The test lamp came on.",
            labels: PendingApproval.Labels(approve: "Yes", deny: "No")
        )
    }

    static func hash(_ seed: UInt8) -> Data {
        Data(repeating: seed, count: PendingApproval.tokenHashLength)
    }
}

let testResponder = ApprovalDecision.Responder(channel: "slack", id: "U0TEST1", name: "Tester")

@Suite("Approval repository")
struct ApprovalRepositoryTests {
    @Test("a pending row round-trips and is found by its token hash, never storing a token")
    func roundTrip() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        let row = fixture.pending(run, execution)
        try await fixture.approvals.insert(row)
        #expect(try await fixture.approvals.approval(id: row.id) == row)
        #expect(try await fixture.approvals.approval(tokenHash: ApprovalFixture.hash(1)) == row)
        #expect(try await fixture.approvals.approval(tokenHash: ApprovalFixture.hash(2)) == nil)
        #expect(try await fixture.approvals.approvals(runID: run.id) == [row])
        #expect(try await fixture.approvals.setMessageRef(id: row.id, to: ["channel": "C0TEST", "ts": "1.2"]))
        #expect(try await fixture.approvals.approval(id: row.id)?.messageRef == ["channel": "C0TEST", "ts": "1.2"])
    }

    @Test("a token hash that is not 32 bytes is refused")
    func invalidHash() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        var row = fixture.pending(run, execution)
        row.tokenHash = Data([1, 2, 3])
        await #expect(throws: ApprovalRepositoryError.invalidTokenHash) { try await fixture.approvals.insert(row) }
    }

    @Test("the per-Flow and per-Mac bounds refuse one more pending row (too_many_pending)")
    func bounds() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        for seed in UInt8(1) ... 3 {
            try await fixture.approvals.insert(fixture.pending(run, execution, seed: seed), maxPerFlow: 3)
        }
        await #expect(throws: ApprovalRepositoryError.tooManyPending) {
            try await fixture.approvals.insert(fixture.pending(run, execution, seed: 4), maxPerFlow: 3)
        }
        await #expect(throws: ApprovalRepositoryError.tooManyPending) {
            try await fixture.approvals.insert(fixture.pending(run, execution, seed: 5), maxPerMac: 3)
        }
        // A resolved row no longer counts.
        _ = try await fixture.approvals.answer(
            tokenHash: ApprovalFixture.hash(1), decision: .denied, decidedBy: testResponder, at: instant(1)
        )
        try await fixture.approvals.insert(fixture.pending(run, execution, seed: 6), maxPerFlow: 3)
        #expect(try await fixture.approvals.pendingCount() == 3)
        #expect(try await fixture.approvals.pendingCount(flowID: fixture.flow.id) == 3)
        #expect(try await fixture.approvals.pendingCountsByFlow() == [fixture.flow.id: 3])
    }

    @Test("an answer resolves once; a later one finds it already resolved; an unknown token is unknown")
    func answerOnce() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        try await fixture.approvals.insert(fixture.pending(run, execution))
        let first = try await fixture.approvals.answer(
            tokenHash: ApprovalFixture.hash(1), decision: .approved, decidedBy: testResponder, at: instant(42)
        )
        guard case let .resolved(row) = first else {
            Issue.record("expected resolved, got \(first)")
            return
        }
        #expect(row.state == .answered)
        #expect(row.decision == .approved)
        #expect(row.decidedBy == testResponder)
        #expect(row.decidedAt == instant(42))
        let second = try await fixture.approvals.answer(
            tokenHash: ApprovalFixture.hash(1), decision: .denied, decidedBy: nil, at: instant(43)
        )
        #expect(second == .alreadyResolved(row))
        let unknown = try await fixture.approvals.answer(
            tokenHash: ApprovalFixture.hash(9), decision: .denied, decidedBy: nil, at: instant(43)
        )
        #expect(unknown == .unknown)
        await #expect(throws: ApprovalRepositoryError.invalidDecision) {
            _ = try await fixture.approvals.answer(
                tokenHash: ApprovalFixture.hash(1), decision: .timedOut, decidedBy: nil, at: instant(43)
            )
        }
    }

    @Test("of many answers racing on a file database, exactly one wins (UPDATE … WHERE state = 'pending')")
    func race() async throws {
        try await withTemporaryDatabase { database in
            let fixture = try await ApprovalFixture.make(database: database)
            let (run, execution) = try await fixture.waitingRun()
            try await fixture.approvals.insert(fixture.pending(run, execution))
            let approvals = fixture.approvals
            let results = await withTaskGroup(of: ApprovalResolution?.self) { group in
                for index in 0 ..< 16 {
                    group.addTask {
                        try? await approvals.answer(
                            tokenHash: ApprovalFixture.hash(1), decision: index.isMultiple(of: 2) ? .approved : .denied,
                            decidedBy: testResponder, at: instant(10)
                        )
                    }
                }
                var all: [ApprovalResolution?] = []
                for await result in group {
                    all.append(result)
                }
                return all
            }
            let winners = results.compactMap { result -> PendingApproval? in
                if case let .resolved(row) = result {
                    return row
                }
                return nil
            }
            #expect(winners.count == 1)
            let losers = results.filter {
                if case .alreadyResolved = $0 {
                    true
                } else {
                    false
                }
            }
            #expect(losers.count == 15)
            #expect(try await approvals.approval(tokenHash: ApprovalFixture.hash(1))?.decision == winners.first?
                .decision)
        }
    }

    @Test("an answer at or after expires_at does not win; expire records decided_at = expires_at")
    func lateAnswerAndExpire() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        let row = fixture.pending(run, execution, timeout: 60)
        try await fixture.approvals.insert(row)
        let late = try await fixture.approvals.answer(
            tokenHash: ApprovalFixture.hash(1), decision: .approved, decidedBy: testResponder, at: instant(60)
        )
        #expect(late == .expired(row))
        guard case let .resolved(expired) = try await fixture.approvals.expire(id: row.id) else {
            Issue.record("expected the expiry to resolve the row")
            return
        }
        #expect(expired.state == .timedOut)
        #expect(expired.decision == .timedOut)
        #expect(expired.decidedBy == nil)
        #expect(expired.decidedAt == instant(60))
        #expect(try await fixture.approvals.expire(id: row.id) == .alreadyResolved(expired))
        #expect(try await fixture.approvals.expire(id: UUID()) == .unknown)
    }

    @Test("expireDue times out exactly the rows past their deadline, by deadline")
    func expireDue() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        let soon = fixture.pending(run, execution, seed: 1, timeout: 30)
        let sooner = fixture.pending(run, execution, seed: 2, timeout: 20)
        let later = fixture.pending(run, execution, seed: 3, timeout: 3600)
        for row in [soon, sooner, later] {
            try await fixture.approvals.insert(row)
        }
        let due = try await fixture.approvals.expireDue(at: instant(30))
        #expect(due.map(\.id) == [sooner.id, soon.id])
        #expect(due.map(\.decidedAt) == [instant(20), instant(30)])
        #expect(try await fixture.approvals.pending().map(\.id) == [later.id])
        #expect(try await fixture.approvals.expireDue(at: instant(31)).isEmpty)
    }

    @Test("cancel by id, by run and by Flow resolves only pending rows, with no decision")
    func cancel() async throws {
        let fixture = try await ApprovalFixture.make()
        let (runA, executionA) = try await fixture.waitingRun(at: 0)
        let (runB, executionB) = try await fixture.waitingRun(at: 10)
        let first = fixture.pending(runA, executionA, seed: 1)
        let answered = fixture.pending(runA, executionA, seed: 2)
        let other = fixture.pending(runB, executionB, seed: 3, start: 10)
        let lone = fixture.pending(runB, executionB, seed: 4, start: 11)
        for row in [first, answered, other, lone] {
            try await fixture.approvals.insert(row)
        }
        _ = try await fixture.approvals.answer(
            tokenHash: ApprovalFixture.hash(2), decision: .approved, decidedBy: testResponder, at: instant(5)
        )
        guard case let .resolved(single) = try await fixture.approvals.cancel(id: lone.id, at: instant(12)) else {
            Issue.record("expected the cancel to resolve the row")
            return
        }
        #expect(single.state == .cancelled)
        #expect(single.decision == nil)
        #expect(single.decidedAt == instant(12))

        let byRun = try await fixture.approvals.cancel(runID: runA.id, at: instant(20))
        #expect(byRun.map(\.id) == [first.id])
        #expect(byRun.allSatisfy { $0.state == .cancelled && $0.decidedAt == instant(20) })
        #expect(try await fixture.approvals.approval(id: answered.id)?.state == .answered)

        let byFlow = try await fixture.approvals.cancel(flowID: fixture.flow.id, at: instant(30))
        #expect(byFlow.map(\.id) == [other.id])
        #expect(try await fixture.approvals.pendingCount() == 0)
        #expect(try await fixture.approvals.cancel(flowID: fixture.flow.id, at: instant(40)).isEmpty)
    }

    @Test("refused responders are counted on the row; counts carry only numbers for the window")
    func refusedAndCounts() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        try await fixture.approvals.insert(fixture.pending(run, execution, seed: 1, start: 0))
        try await fixture.approvals.insert(fixture.pending(run, execution, seed: 2, start: 100, timeout: 10))
        try await fixture.approvals.insert(fixture.pending(run, execution, seed: 3, start: 100))
        try await fixture.approvals.insert(fixture.pending(run, execution, seed: 4, start: 100))
        #expect(try await fixture.approvals.recordRefusedResponder(tokenHash: ApprovalFixture.hash(1)))
        #expect(try await fixture.approvals.recordRefusedResponder(tokenHash: ApprovalFixture.hash(3)))
        #expect(try await fixture.approvals.recordRefusedResponder(tokenHash: ApprovalFixture.hash(3)))
        #expect(try await fixture.approvals.recordRefusedResponder(tokenHash: ApprovalFixture.hash(9)) == false)
        #expect(try await fixture.approvals.approval(tokenHash: ApprovalFixture.hash(3))?.refusedResponders == 2)
        _ = try await fixture.approvals.answer(
            tokenHash: ApprovalFixture.hash(3), decision: .approved, decidedBy: testResponder, at: instant(105)
        )
        _ = try await fixture.approvals.expireDue(at: instant(200))
        let counts = try await fixture.approvals.counts(since: instant(50))
        #expect(counts == ApprovalCounts(pending: 2, answered: 1, timedOut: 1, refused: 2))
    }

    @Test("deleting the run deletes its pending rows (ON DELETE CASCADE)")
    func cascade() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, execution) = try await fixture.waitingRun()
        try await fixture.approvals.insert(fixture.pending(run, execution))
        try await FlowRepository(database: fixture.database).delete(id: fixture.flow.id)
        #expect(try await fixture.approvals.approval(tokenHash: ApprovalFixture.hash(1)) == nil)
    }
}

@Suite("Waiting runs")
struct WaitingRunTests {
    @Test("loadRunTree returns the run and its executions in start order; nil for an unknown run")
    func loadTree() async throws {
        let fixture = try await ApprovalFixture.make()
        let (run, waiting) = try await fixture.waitingRun()
        let tree = try #require(try await fixture.runs.loadRunTree(run.id))
        #expect(tree.run == run)
        #expect(tree.run.status == .waiting)
        #expect(tree.executions.map(\.status) == [.succeeded, .waiting])
        #expect(tree.executions.last == waiting)
        #expect(try await fixture.runs.loadRunTree(RunID()) == nil)

        var resumed = run
        resumed.status = .running
        try await fixture.runs.recordRunResumed(resumed)
        #expect(try await fixture.runs.run(id: run.id) == resumed)
    }

    @Test("waiting-run queries list and count only waiting runs")
    func waitingQueries() async throws {
        let fixture = try await ApprovalFixture.make()
        let other = try await FlowRepository(database: fixture.database).save(Flow(slug: "other", name: "Other"))
        let (first, _) = try await fixture.waitingRun(at: 0)
        let (second, _) = try await fixture.waitingRun(at: 10)
        let (third, _) = try await fixture.waitingRun(at: 20, flowID: other.id)
        let done = Run(
            flowID: fixture.flow.id,
            flowVersion: 1,
            status: .succeeded,
            startedAt: instant(30),
            finishedAt: instant(31)
        )
        try await fixture.runs.recordRunFinished(done)
        #expect(try await fixture.runs.waitingRuns().map(\.id) == [first.id, second.id, third.id])
        #expect(try await fixture.runs.waitingRuns(flowID: fixture.flow.id).map(\.id) == [first.id, second.id])
        #expect(try await fixture.runs.waitingRunCount() == 3)
        #expect(try await fixture.runs.waitingRunCount(flowID: other.id) == 1)
        #expect(try await fixture.runs.runs(status: .waiting).count == 3)
    }

    @Test("markInterruptedRuns aborts running runs but leaves waiting runs and their executions alone")
    func markInterruptedSkipsWaiting() async throws {
        let fixture = try await ApprovalFixture.make()
        let (waiting, _) = try await fixture.waitingRun(at: 0)
        let running = Run(flowID: fixture.flow.id, flowVersion: 1, status: .running, startedAt: instant(5))
        try await fixture.runs.recordRunStarted(running)
        #expect(try await fixture.runs.markInterruptedRuns(at: instant(100)) == 1)
        #expect(try await fixture.runs.run(id: running.id)?.status == .aborted)
        #expect(try await fixture.runs.run(id: waiting.id) == waiting)
        #expect(try await fixture.runs.executions(of: waiting.id).map(\.status) == [.succeeded, .waiting])
    }

    @Test("retention never deletes a waiting run, by age or by size, nor its pending row")
    func pruneSkipsWaiting() async throws {
        let fixture = try await ApprovalFixture.make()
        let (waiting, execution) = try await fixture.waitingRun(at: 0)
        try await fixture.approvals.insert(fixture.pending(waiting, execution))
        let old = Run(
            flowID: fixture.flow.id,
            flowVersion: 1,
            status: .succeeded,
            startedAt: instant(1),
            finishedAt: instant(2)
        )
        try await fixture.runs.recordRunFinished(old)
        let byAge = try await fixture.runs.prune(olderThan: instant(50), maxBytes: .max)
        #expect(byAge.runsDeleted == 1)
        let bySize = try await fixture.runs.prune(olderThan: instant(-1), maxBytes: 0)
        #expect(bySize.runsDeleted == 0)
        #expect(try await fixture.runs.run(id: waiting.id) != nil)
        #expect(try await fixture.approvals.pendingCount() == 1)
    }

    @Test("flow_versions keeps 50 but never prunes a version a waiting run references")
    func versionRetentionExemption() async throws {
        let fixture = try await ApprovalFixture.make()
        let flows = FlowRepository(database: fixture.database)
        let base = fixture.flow.version
        let (waiting, _) = try await fixture.waitingRun()
        #expect(waiting.flowVersion == base)
        var current = fixture.flow
        for step in 1 ... 60 {
            current.description = "edit \(step)"
            current = try await flows.save(current, at: instant(Double(step)))
        }
        let kept = try await flows.versions(of: fixture.flow.id).map(\.version)
        #expect(kept.count == FlowRepository.keptVersions + 1)
        #expect(kept.contains(base))
        #expect(kept.contains(base + 1) == false)
        let snapshot = try #require(try await flows.flow(id: fixture.flow.id, version: base))
        #expect(snapshot.version == base)
        #expect(snapshot.description == fixture.flow.description)
        #expect(try await flows.flow(id: fixture.flow.id, version: base + 60)?.description == "edit 60")
        #expect(try await flows.flow(id: fixture.flow.id, version: base + 5) == nil)

        // Once the run is no longer waiting, the next save prunes the old version.
        var done = waiting
        done.status = .succeeded
        done.finishedAt = instant(100)
        try await fixture.runs.recordRunFinished(done)
        _ = try await flows.save(current, at: instant(200))
        #expect(try await flows.versions(of: fixture.flow.id).map(\.version).contains(base) == false)
    }

    @Test("a waiting run and its pending row survive a relaunch: the file reopens, recovery skips them")
    func survivesRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("flowstore-relaunch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent(AppDatabase.fileName, isDirectory: false)
        let runID: RunID
        let approvalID: UUID
        do {
            let fixture = try await ApprovalFixture.make(database: AppDatabase.open(at: url))
            let (run, execution) = try await fixture.waitingRun()
            let row = fixture.pending(run, execution)
            try await fixture.approvals.insert(row)
            let hung = Run(flowID: fixture.flow.id, flowVersion: 1, status: .running, startedAt: instant(3))
            try await fixture.runs.recordRunStarted(hung)
            runID = run.id
            approvalID = row.id
        }
        let reopened = try AppDatabase.open(at: url)
        let runs = RunRepository(database: reopened)
        let approvals = ApprovalRepository(database: reopened)
        #expect(try await runs.markInterruptedRuns(at: instant(1000)) == 1)
        let tree = try #require(try await runs.loadRunTree(runID))
        #expect(tree.run.status == .waiting)
        #expect(tree.executions.map(\.status) == [.succeeded, .waiting])
        #expect(try await approvals.pending().map(\.id) == [approvalID])
        #expect(try await ApprovalChannelRepository(database: reopened).channel(slug: "mac") != nil)
        let answer = try await approvals.answer(
            tokenHash: ApprovalFixture.hash(1), decision: .approved, decidedBy: .mac, at: instant(500)
        )
        guard case let .resolved(row) = answer else {
            Issue.record("expected the answer after relaunch to resolve the row")
            return
        }
        #expect(row.decidedBy == .mac)
    }
}

@Suite("Approval channels")
struct ApprovalChannelRepositoryTests {
    @Test("v012 seeds one enabled mac channel with the fixed id and no config")
    func seeded() async throws {
        let channels = try await ApprovalChannelRepository(database: AppDatabase.inMemory()).list()
        #expect(channels.count == 1)
        let mac = try #require(channels.first)
        #expect(mac.id == ApprovalChannelRecord.macChannelID)
        #expect(mac.slug == "mac")
        #expect(mac.kind == .mac)
        #expect(mac.name == "This Mac")
        #expect(mac.enabled)
        #expect(mac.config == .object([:]))
    }

    @Test("save inserts and updates by id, keeping created_at; channels list mac first, then by name")
    func saveAndList() async throws {
        let database = try AppDatabase.inMemory()
        let repository = ApprovalChannelRepository(database: database)
        #expect(try await repository.hasEnabledRemoteChannel() == false)
        let slack = ApprovalChannelRecord(
            slug: "slack-home", kind: .slack, name: "Slack home",
            config: [
                "bot_token": "slack_approvals",
                "signing_secret": "slack_approvals_signing",
                "channel_id": "C0TEST",
                "responders": ["U0TEST1"],
            ],
            createdAt: instant(0), updatedAt: instant(0)
        )
        let saved = try await repository.save(slack, at: instant(10))
        #expect(saved.updatedAt == instant(10))
        #expect(try await repository.channel(id: slack.id) == saved)
        #expect(try await repository.channel(slug: "slack-home") == saved)
        #expect(try await repository.hasEnabledRemoteChannel())

        var renamed = saved
        renamed.name = "Another"
        renamed.enabled = false
        renamed.createdAt = instant(99)
        let updated = try await repository.save(renamed, at: instant(20))
        #expect(updated.createdAt == instant(0))
        #expect(try await repository.hasEnabledRemoteChannel() == false)
        let discord = try await repository.save(ApprovalChannelRecord(slug: "discord", kind: .discord, name: "Discord"))
        #expect(try await repository.list().map(\.slug) == ["mac", "slack-home", "discord"])
        #expect(try await repository.delete(id: discord.id))
        #expect(try await repository.delete(id: discord.id) == false)
    }

    @Test("invalid slugs, taken slugs, a non-object config and changes to the mac channel are refused")
    func refusals() async throws {
        let repository = try ApprovalChannelRepository(database: AppDatabase.inMemory())
        for slug in ["", "Slack", "-x", "a b", "slack.home", String(repeating: "a", count: 65)] {
            await #expect(throws: ApprovalChannelRepositoryError.invalidSlug(slug)) {
                try await repository.save(ApprovalChannelRecord(slug: slug, kind: .slack, name: "S"))
            }
        }
        #expect(ApprovalChannelRecord.isValidSlug("slack_home-2"))
        await #expect(throws: ApprovalChannelRepositoryError.slugTaken("mac")) {
            try await repository.save(ApprovalChannelRecord(slug: "mac", kind: .slack, name: "S"))
        }
        await #expect(throws: ApprovalChannelRepositoryError.configNotObject) {
            try await repository.save(ApprovalChannelRecord(slug: "s", kind: .slack, name: "S", config: ["x"]))
        }
        await #expect(throws: ApprovalChannelRepositoryError.builtInChannel) {
            try await repository.save(ApprovalChannelRecord(slug: "mac2", kind: .mac, name: "Second Mac"))
        }
        await #expect(throws: ApprovalChannelRepositoryError.builtInChannel) {
            try await repository.delete(id: ApprovalChannelRecord.macChannelID)
        }
        var mac = try #require(try await repository.channel(slug: "mac"))
        mac.kind = .slack
        await #expect(throws: ApprovalChannelRepositoryError.builtInChannel) { try await repository.save(mac) }
        mac.kind = .mac
        mac.enabled = false
        #expect(try await repository.save(mac).enabled == false)
    }

    @Test("replaceAll (restore) swaps the remote channels, keeps the mac row, and never touches pending rows")
    func replaceAll() async throws {
        let fixture = try await ApprovalFixture.make()
        let repository = ApprovalChannelRepository(database: fixture.database)
        let local = try await repository.save(ApprovalChannelRecord(slug: "local", kind: .slack, name: "Local"))
        let (run, execution) = try await fixture.waitingRun()
        var row = fixture.pending(run, execution)
        row.channelID = local.id
        try await fixture.approvals.insert(row)

        let restored = ApprovalChannelRecord(
            slug: "restored", kind: .discord, name: "Restored", config: ["public_key": "ab"],
            createdAt: instant(1), updatedAt: instant(2)
        )
        let list = try await repository.replaceAll(with: [restored])
        #expect(list.map(\.slug) == ["mac", "restored"])
        #expect(list.last == restored)
        #expect(try await fixture.approvals.approval(id: row.id) == row)

        // A backup's own mac row lands under the fixed id.
        let otherMac = ApprovalChannelRecord(slug: "mac", kind: .mac, name: "Old Mac", enabled: false)
        let again = try await repository.replaceAll(with: [otherMac])
        #expect(again.map(\.id) == [ApprovalChannelRecord.macChannelID])
        #expect(again.first?.enabled == false)
        await #expect(throws: ApprovalChannelRepositoryError.slugTaken("dup")) {
            try await repository.replaceAll(with: [
                ApprovalChannelRecord(slug: "dup", kind: .slack, name: "A"),
                ApprovalChannelRecord(slug: "dup", kind: .discord, name: "B"),
            ])
        }
        #expect(try await repository.list().map(\.name) == ["Old Mac"], "a refused restore stores nothing")
    }
}

@Suite("Approval settings and migration")
struct ApprovalSettingsTests {
    @Test("approvals.port defaults to 8645, accepts 0…65535 and falls back otherwise")
    func port() async throws {
        let database = try AppDatabase.inMemory()
        #expect(try await database.approvalsPort() == 8645)
        try await database.setSetting(SettingsKey.approvalsPort, to: 0)
        #expect(try await database.approvalsPort() == 0)
        try await database.setSetting(SettingsKey.approvalsPort, to: 9000)
        #expect(try await database.approvalsPort() == 9000)
        try await database.setSetting(SettingsKey.approvalsPort, to: 70000)
        #expect(try await database.approvalsPort() == 8645)
        try await database.setSetting(SettingsKey.approvalsPort, to: "x")
        #expect(try await database.approvalsPort() == 8645)
    }

    @Test("approvals.public_url assumes https, strips any path and clears on empty text", arguments: [
        ("my-mac.example.ts.net", "https://my-mac.example.ts.net"),
        ("https://My-Mac.Example.ts.net/approvals/slack?x=1#y", "https://my-mac.example.ts.net"),
        ("http://approvals.example.com:8443/", "https://approvals.example.com:8443"),
        ("  https://user:pass@host.example.com/path  ", "https://host.example.com"),
    ])
    func publicURL(input: String, stored: String) async throws {
        let database = try AppDatabase.inMemory()
        #expect(try await database.setApprovalsPublicURL(input) == stored)
        #expect(try await database.approvalsPublicURL() == stored)
    }

    @Test("an empty or unusable public URL removes the key")
    func publicURLCleared() async throws {
        let database = try AppDatabase.inMemory()
        try await database.setApprovalsPublicURL("host.example.com")
        for text in ["", "   ", "ftp://host.example.com", "https://", "https://bad host/"] {
            try await database.setApprovalsPublicURL("host.example.com")
            #expect(try await database.setApprovalsPublicURL(text) == nil, "\(text)")
            #expect(try await database.setting(SettingsKey.approvalsPublicURL) == nil)
        }
    }

    @Test("v011 → v012 adds the two tables and the mac row and keeps every row written before it")
    func upgradeFromV11() async throws {
        let queue = try SchemaFixtureTests.database(upTo: "v011_custom_capability_aliases")
        try await queue.write { db in
            try Fixtures.insertFlowWithOneAction(db)
        }
        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 14)
        #expect(try await ApprovalChannelRepository(database: database).list().map(\.slug) == ["mac"])
        #expect(try await ApprovalRepository(database: database).pendingCount() == 0)
        let runs = try await database.read { db in try String.fetchAll(db, sql: "SELECT id FROM runs") }
        #expect(runs == ["run-1"])
    }
}
