// ApprovalCoordinator+Lifecycle — timers, reconcile at launch / wake / clock change, the cancel paths (runs drawer,
// Flow disabled, Flow deleted) and the counts (ADR 0040 §3 "Timeouts", "Resume", §8).

import FlowEngine
import FlowStore
import Foundation

/// Counts for `RuntimeStatus.approvals` and diagnostics (ADR 0040 §8): numbers only.
public struct ApprovalsActivity: Sendable, Hashable {
    public var pending = 0
    public var answered24h = 0
    public var timedOut24h = 0
    public var refused24h = 0

    public init(pending: Int = 0, answered24h: Int = 0, timedOut24h: Int = 0, refused24h: Int = 0) {
        self.pending = pending
        self.answered24h = answered24h
        self.timedOut24h = timedOut24h
        self.refused24h = refused24h
    }
}

extension ApprovalCoordinator {
    /// Launch (after `markInterruptedRuns`), wake and clock change (ADR 0040 §3): every pending row past its deadline
    /// resolves `timed_out` at `expires_at` and its run resumes on the `on_timeout` port; every other pending row gets
    /// its timer (re-armed on the clock as it now stands). With `repost`, a channel that re-posts (`mac`) shows each
    /// pending question that is no longer on screen again with a fresh token, so a dismissed notification never
    /// silently becomes a timeout; one still showing keeps its token, so a click on it stays valid. Answers clicked
    /// before the runtime started are applied before this runs (`AppRuntime.openMacAnswers`).
    func reconcile(repost: Bool) async {
        let now = await clock.now
        let due: [PendingApproval]
        do {
            due = try await approvals.expireDue(at: now)
        } catch {
            log("approvals: reconcile failed store")
            return
        }
        for row in due {
            log("approvals: timed out")
            await finish(row)
        }
        let pending = await (try? approvals.pending()) ?? []
        for row in pending {
            arm(row)
            if repost {
                await self.repost(row)
            }
        }
        if !due.isEmpty || !pending.isEmpty {
            onChange()
        }
    }

    /// Launch only, after `markInterruptedRuns` and before queued Mac answers and ``reconcile(repost:)``: a pending row
    /// whose run is not `waiting` (the app ended between the post and the `waiting` record, so the run ended
    /// `app_restart`; or the run is gone) can resume nothing. It is cancelled and its message withdrawn ("Cancelled
    /// in Sereno"), so it is never re-posted, never "answered" for nothing and not counted against the bounds. Not for
    /// wake: then a run still posting its question is legitimately `running`.
    func withdrawOrphans() async {
        let now = await clock.now
        let pending = await (try? approvals.pending()) ?? []
        var withdrawn = 0
        for row in pending {
            // A store that cannot be read decides nothing: the row stays and the next launch looks again.
            let run: Run?
            do {
                run = try await runRepository.run(id: row.runID)
            } catch {
                continue
            }
            guard run?.status != .waiting else { continue }
            if case let .resolved(cancelled)? = try? await approvals.cancel(id: row.id, at: now) {
                withdrawn += 1
                await withdraw([cancelled], reason: .cancelled)
            }
        }
        if withdrawn > 0 {
            log("approvals: withdrew orphaned count=\(withdrawn)")
            onChange()
        }
    }

    /// Cancels every timer (the runtime is stopping). Pending rows stay pending: waiting is what survives a stop.
    func stop() {
        for timer in timers.values {
            timer.cancel()
        }
        timers = [:]
        armed = [:]
    }

    /// The runs drawer's Cancel (ADR 0040 §3): the run's pending rows become `cancelled`, the messages say "Cancelled
    /// in Sereno", and the run ends `aborted` with `cancelled`.
    /// - Throws: `ActionError` `run_not_waiting` when the run is not waiting (and had no open question).
    func cancel(runID: RunID, reason: WaitingRunCancellation = .cancelled) async throws {
        let now = await clock.now
        let rows = try await approvals.cancel(runID: runID, at: now)
        await withdraw(rows, reason: reason)
        do {
            try await runs?.cancelWaiting(runID, reason: reason)
        } catch let error as ActionError where error.code == ActionError.RunnerCode.runNotWaiting && !rows.isEmpty {
            log("approvals: cancel found no waiting run")
        }
        onChange()
    }

    /// A Flow was disabled or is about to be deleted (ADR 0040 §3): its pending questions are withdrawn and its
    /// waiting runs end `aborted` with `flow_disabled` / `flow_deleted`. Returns how many runs were cancelled.
    @discardableResult
    func cancel(flowID: FlowID, reason: WaitingRunCancellation) async -> Int {
        let now = await clock.now
        let rows = await (try? approvals.cancel(flowID: flowID, at: now)) ?? []
        await withdraw(rows, reason: reason)
        let waiting = await (try? runRepository.waitingRuns(flowID: flowID)) ?? []
        // A run whose question was still being posted is not `waiting` in the store yet; its withdrawn row names it.
        // `cancelWaiting` waits for it to pause, then ends it, so it never waits on a question nobody can answer.
        var ids = waiting.map(\.id)
        for row in rows where !ids.contains(row.runID) {
            ids.append(row.runID)
        }
        var cancelled = 0
        for id in ids {
            do {
                try await runs?.cancelWaiting(id, reason: reason)
                cancelled += 1
            } catch {
                log("approvals: cancel found no waiting run")
            }
        }
        if !rows.isEmpty || cancelled > 0 {
            log("approvals: cancelled reason=\(reason.rawValue) count=\(rows.count)")
            onChange()
        }
        return cancelled
    }

    /// A Flow was deleted without ``cancel(flowID:reason:)`` first (its runs and rows went with it): the messages this
    /// coordinator still knows are withdrawn ("Cancelled in Sereno") and their timers dropped.
    func forget(flowID: FlowID) async {
        let gone = armed.values.filter { $0.flowID == flowID }
        for row in gone {
            disarm(row.id)
            if let channel = try? await channelRepository.channel(id: row.channelID) {
                await update(row, channel: channel, outcome: .cancelled(.flowDeleted))
            }
        }
        if !gone.isEmpty {
            onChange()
        }
    }

    /// Pending questions that went to the channel `channelID` (a channel with any cannot be deleted or turned off).
    func openQuestionCount(channelID: UUID) async throws -> Int {
        try await approvals.pending().count { $0.channelID == channelID }
    }

    /// The counts block for the 24 hours before `now`.
    func activity(now: Date) async -> ApprovalsActivity {
        guard let counts = try? await approvals.counts(since: now.addingTimeInterval(-86400)) else {
            return ApprovalsActivity()
        }
        return ApprovalsActivity(
            pending: counts.pending, answered24h: counts.answered, timedOut24h: counts.timedOut,
            refused24h: counts.refused
        )
    }
}

extension ApprovalCoordinator {
    /// Arms (or re-arms) the timer of a pending row: it fires at `expires_at` on the injected clock.
    func arm(_ row: PendingApproval) {
        timers[row.id]?.cancel()
        armed[row.id] = row
        let clock = clock
        let id = row.id
        let deadline = row.expiresAt
        timers[id] = Task { [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            await self?.timerFired(id)
        }
    }

    func disarm(_ id: UUID) {
        timers.removeValue(forKey: id)?.cancel()
        armed[id] = nil
    }

    private func timerFired(_ id: UUID) async {
        timers[id] = nil
        await expire(id)
    }

    /// Resolves the pending row `id` `timed_out` (at `expires_at`) and resumes its run; nothing when it already closed.
    func expire(_ id: UUID) async {
        guard case let .resolved(row) = try? await approvals.expire(id: id) else {
            disarm(id)
            return
        }
        log("approvals: timed out")
        await finish(row)
    }

    /// Posts a pending question again with a fresh token (the store only ever held the old token's hash), unless it is
    /// still on screen: then its message and token stay as they are.
    private func repost(_ row: PendingApproval) async {
        guard let channel = try? await channelRepository.channel(id: row.channelID), channel.enabled,
              let implementation = channels[channel.kind], implementation.repostsPendingQuestions,
              await !implementation.isShowing(approvalID: row.id)
        else { return }
        let token = ApprovalToken.generate()
        guard await (try? approvals.replaceTokenHash(id: row.id, with: ApprovalToken.hash(token))) == true else {
            return
        }
        let flow = await (try? flows.flow(id: row.flowID))
        let homeName = channel.kind == .mac ? await homeSubtitle(flow?.homeID) : nil
        let question = ApprovalQuestion(
            approvalID: row.id, token: token, title: row.renderedTitle, body: row.renderedBody, labels: row.labels,
            flowName: flow?.name ?? "Sereno", channel: channel, requestedAt: row.requestedAt,
            expiresAt: row.expiresAt, onTimeout: row.onTimeout, responders: row.responders, isRepost: true,
            homeName: homeName
        )
        do {
            let reference = try await implementation.post(question)
            _ = try? await approvals.setMessageRef(id: row.id, to: reference)
            log("approvals: reposted kind=\(channel.kind.rawValue)")
        } catch {
            log("approvals: repost failed kind=\(channel.kind.rawValue)")
        }
    }

    /// Drops the timers of cancelled rows and withdraws their messages.
    private func withdraw(_ rows: [PendingApproval], reason: WaitingRunCancellation) async {
        for row in rows {
            disarm(row.id)
            if let channel = try? await channelRepository.channel(id: row.channelID) {
                await update(row, channel: channel, outcome: .cancelled(reason))
            }
        }
    }
}
