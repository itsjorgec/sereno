// ApprovalCoordinator — the runtime side of approvals (ADR 0040 §3, §9): asks questions for the executor, accepts each
// answer once, arms a timer for every pending row on the injected clock, and resumes or cancels the waiting run through
// the `RunCoordinator`. Lifecycle (reconcile, cancel paths, counts) is in `ApprovalCoordinator+Lifecycle.swift`.

import FlowEngine
import FlowStore
import Foundation
import os

/// The `approvals` log category (`sereno.services`); lines hold only kinds, outcomes, paths, statuses and counts.
public enum ApprovalsLog {
    static let logger = Logger(subsystem: "sereno.services", category: "approvals")
    /// Writes `line` to the os log.
    public static let osLog: @Sendable (String) -> Void = { line in
        logger.info("\(line, privacy: .public)")
    }
}

/// One actor per runtime (ADR 0017). Internal: nothing outside this package can construct one or call ``answer(_:)``.
/// It never answers a question by itself: an answer reaches it only from the
/// approvals listener after a vendor signature check (``answer(_:)``) or from this Mac's notification delegate through
/// `AppRuntime.answerApproval(fromNotification:)`. Log lines carry kinds, decisions and counts, never a token, an id,
/// a user id, a Flow name or a device name.
actor ApprovalCoordinator {
    let approvals: ApprovalRepository
    let channelRepository: ApprovalChannelRepository
    let flows: FlowRepository
    /// The Mac notification's home name (ADR 0041 open question 6), from the `homes` cache.
    let homeSubtitle: @Sendable (HomeID?) async -> String?
    let runRepository: RunRepository
    let clock: any SchedulerClock
    let channels: [ApprovalChannelRecord.Kind: any ApprovalChannel]
    let wording: ApprovalWording
    let log: @Sendable (String) -> Void
    let onChange: @Sendable () -> Void
    weak var runs: RunCoordinator?
    /// One timer per pending row this coordinator armed, by approval id.
    var timers: [UUID: Task<Void, Never>] = [:]
    /// The pending rows behind ``timers`` (what a deleted Flow's messages are withdrawn from).
    var armed: [UUID: PendingApproval] = [:]

    init(
        database: AppDatabase,
        clock: any SchedulerClock,
        channels: [any ApprovalChannel],
        wording: ApprovalWording = ApprovalWording(),
        log: @escaping @Sendable (String) -> Void = ApprovalsLog.osLog,
        onChange: @escaping @Sendable () -> Void = {}
    ) {
        approvals = ApprovalRepository(database: database)
        channelRepository = ApprovalChannelRepository(database: database)
        flows = FlowRepository(database: database)
        homeSubtitle = AppRuntime.homeSubtitle(in: database)
        runRepository = RunRepository(database: database)
        self.clock = clock
        self.channels = Dictionary(channels.map { ($0.kind, $0) }, uniquingKeysWith: { _, last in last })
        self.wording = wording
        self.log = log
        self.onChange = onChange
    }

    /// The runner whose waiting runs this coordinator resumes and cancels (held weakly: the runner's executors hold
    /// this coordinator).
    func attach(_ runs: RunCoordinator) {
        self.runs = runs
    }

    // MARK: - Asking

    /// The executor's work (ADR 0040 §3 "Suspension"): render, check the channel and responders, write the pending
    /// row (the per-Flow and per-Mac bounds checked in the same transaction), post, store the `message_ref`, arm the
    /// timer. A post that fails cancels the row and throws `approval_channel_error`.
    func ask(_ input: ExecutionInput) async throws -> ApprovalHandle {
        let config = try ApprovalRendering.config(input.action.config)
        let channel = try await channelRecord(slug: config.channel)
        guard channel.enabled else {
            throw ActionError(
                code: Approvals.Code.channelError,
                message: "The approval channel “\(channel.name)” is off."
            )
        }
        guard let implementation = channels[channel.kind] else {
            throw ActionError(
                code: Approvals.Code.channelError,
                message: "\(channel.kind.rawValue.capitalized) approval channels are not available in this build."
            )
        }
        let text = try ApprovalRendering.render(config, context: input.context)
        let timeout = try config.timeoutSeconds(context: input.context)
        let responders = Self.responders(config: config, channel: channel)
        if channel.kind != .mac, responders.isEmpty {
            throw ActionError(
                code: ActionError.RunnerCode.invalidConfig,
                message: "responders: name at least one responder, here or in the channel's settings."
            )
        }
        let token = ApprovalToken.generate()
        let now = await clock.now
        let row = PendingApproval(
            runID: input.run.id, executionID: input.executionID, flowID: input.flow.id,
            flowVersion: input.run.flowVersion, channelID: channel.id, tokenHash: ApprovalToken.hash(token),
            requestedAt: now, expiresAt: now.addingTimeInterval(timeout), onTimeout: config.onTimeout,
            responders: responders, renderedTitle: text.title, renderedBody: text.body, labels: text.labels
        )
        try await insert(row)
        let question = await ApprovalQuestion(
            approvalID: row.id, token: token, title: text.title, body: text.body, labels: text.labels,
            flowName: input.flow.name, channel: channel, requestedAt: row.requestedAt, expiresAt: row.expiresAt,
            onTimeout: row.onTimeout, responders: responders,
            homeName: channel.kind == .mac ? homeSubtitle(input.flow.homeID) : nil
        )
        let reference = try await post(question, row: row, through: implementation)
        _ = try? await approvals.setMessageRef(id: row.id, to: reference)
        if let stored = try? await approvals.approval(id: row.id) {
            if stored.state == .pending {
                arm(stored)
            } else if stored.state == .cancelled {
                // Withdrawn while it was being posted (its Flow turned off or deleted, the run cancelled): the cancel
                // could not reach a message that did not exist yet. The run is ended by that cancel once it pauses.
                try? await implementation.update(
                    message(stored, reference: reference, flowName: question.flowName, channel: channel),
                    outcome: .cancelled(.cancelled)
                )
            }
        }
        log("approvals: asked kind=\(channel.kind.rawValue)")
        onChange()
        return row.handle
    }

    private func channelRecord(slug: String) async throws -> ApprovalChannelRecord {
        let found: ApprovalChannelRecord?
        do {
            found = try await channelRepository.channel(slug: slug)
        } catch {
            throw ActionError(code: Approvals.Code.channelError, message: "The approval channels could not be read.")
        }
        guard let found else {
            throw ActionError(
                code: Approvals.Code.channelUnknown, message: "No approval channel “\(slug)” on this Mac."
            )
        }
        return found
    }

    /// The config's responders, else the channel's `config.responders`; none on `mac`.
    static func responders(config: ApprovalConfig, channel: ApprovalChannelRecord) -> [String] {
        guard channel.kind != .mac else { return [] }
        let own = config.responders.filter { !$0.allSatisfy(\.isWhitespace) }
        if !own.isEmpty {
            return own
        }
        return channel.config["responders"]?.arrayValue?.compactMap(\.stringValue)
            .filter { !$0.allSatisfy(\.isWhitespace) } ?? []
    }

    private func insert(_ row: PendingApproval) async throws {
        do {
            try await approvals.insert(row)
        } catch ApprovalRepositoryError.tooManyPending {
            log("approvals: refused too_many_pending")
            throw ActionError(
                code: Approvals.Code.tooManyPending,
                message: "Too many approvals are waiting for an answer (at most \(Approvals.maxPendingPerFlow) per "
                    + "Flow and \(Approvals.maxPendingPerMac) on this Mac)."
            )
        } catch {
            throw ActionError(code: Approvals.Code.channelError, message: "The question could not be recorded.")
        }
    }

    private func post(
        _ question: ApprovalQuestion,
        row: PendingApproval,
        through channel: any ApprovalChannel
    ) async throws -> JSONValue {
        let reference: JSONValue
        do {
            reference = try await channel.post(question)
        } catch {
            _ = try? await approvals.cancel(id: row.id, at: clock.now)
            if error is CancellationError || Task.isCancelled {
                throw CancellationError()
            }
            let detail = (error as? ApprovalChannelError)?.message ?? "The channel could not be reached."
            log("approvals: post failed kind=\(question.channel.kind.rawValue)")
            throw ActionError(
                code: Approvals.Code.channelError,
                message: "The question could not be posted to “\(question.channel.name)”. \(detail)"
            )
        }
        if Task.isCancelled {
            // The step timed out or the run was cancelled while the vendor answered: withdraw the question.
            _ = try? await approvals.cancel(id: row.id, at: clock.now)
            try? await channel.update(message(
                row,
                reference: reference,
                flowName: question.flowName,
                channel: question.channel
            ), outcome: .cancelled(.cancelled))
            throw CancellationError()
        }
        return reference
    }

    // MARK: - Answers

    /// Resolves a verified click (ADR 0040 §3 "An answer is accepted once"): the token is hashed and matched in
    /// constant time against a row of the verifying channel; a closed or unknown question is `.closed`; a clicker off
    /// the responder list is `.refused` and counted; otherwise one `UPDATE … WHERE state = 'pending'` decides, so of
    /// two racing answers exactly one is `.accepted`, and the run resumes on the decision's port.
    func answer(_ answer: ApprovalAnswer) async -> ApprovalAnswerResult {
        guard answer.decision != .timedOut, ApprovalToken.isWellFormed(answer.token) else { return .closed(nil) }
        let hash = ApprovalToken.hash(answer.token)
        let found: PendingApproval?
        do {
            found = try await approvals.approval(tokenHash: hash)
        } catch {
            log("approvals: answer failed store")
            return .closed(nil)
        }
        guard let row = found, ApprovalToken.constantTimeEquals(row.tokenHash, hash),
              row.channelID == answer.channelID
        else { return .closed(nil) }
        guard row.state == .pending else { return .closed(row) }
        // Only the built-in `mac` channel (its fixed id; there is no second one) skips the responder list. Deciding by
        // the channel row would fail open when the row cannot be read or is gone (a restore removed it).
        let isMac = row.channelID == ApprovalChannelRecord.macChannelID
        let kind = isMac ? "mac" : await (try? channelRepository.channel(id: row.channelID))?.kind.rawValue ?? "unknown"
        if !isMac, !row.responders.contains(answer.responder.id ?? "") {
            _ = try? await approvals.recordRefusedResponder(tokenHash: hash)
            log("approvals: refused responder kind=\(kind)")
            onChange()
            return .refused(allowed: row.responders)
        }
        let now = await clock.now
        let resolution: ApprovalResolution
        do {
            resolution = try await approvals.answer(
                tokenHash: hash, decision: answer.decision, decidedBy: answer.responder, at: now
            )
        } catch {
            log("approvals: answer failed store")
            return .closed(row)
        }
        switch resolution {
        case let .resolved(resolved):
            log("approvals: answered kind=\(kind) decision=\(answer.decision.rawValue)")
            await finish(resolved, updateMessage: !answer.updatesMessageInResponse)
            return .accepted(resolved)
        case let .alreadyResolved(resolved):
            return .closed(resolved)
        case .expired:
            await expire(row.id)
            return await .closed(try? approvals.approval(id: row.id))
        case .unknown:
            return .closed(nil)
        }
    }

    /// An answer from this Mac's notification (responder "This Mac"), for the `mac` channel's questions only.
    func answerFromMac(_ answer: MacApprovalAnswer) async -> ApprovalAnswerResult {
        await self.answer(ApprovalAnswer(
            token: answer.token, decision: answer.decision, responder: .mac,
            channelID: ApprovalChannelRecord.macChannelID
        ))
    }

    // MARK: - Resolution

    /// After a row was resolved (answered or timed out): drop its timer, resume the run with the decision, update the
    /// vendor message.
    func finish(_ row: PendingApproval, updateMessage: Bool = true) async {
        disarm(row.id)
        let channel = try? await channelRepository.channel(id: row.channelID)
        let decidedAt = row.decidedAt ?? row.expiresAt
        let outcome = row.decision ?? .timedOut
        let decision = ApprovalDecision(
            outcome: outcome,
            decidedBy: row.decidedBy,
            decidedAt: decidedAt,
            waitedMilliseconds: decidedAt.timeIntervalSince(row.requestedAt) * 1000,
            comment: row.comment,
            channel: channel?.slug ?? ApprovalChannelRecord.macChannelSlug
        )
        await resume(row, decision)
        if updateMessage, let channel {
            let closed: ApprovalMessageOutcome = switch outcome {
            case .approved: .approved(by: row.decidedBy ?? .mac, at: decidedAt)
            case .denied: .denied(by: row.decidedBy ?? .mac, at: decidedAt)
            case .timedOut: .timedOut(onTimeout: row.onTimeout)
            }
            await update(row, channel: channel, outcome: closed)
        }
        onChange()
    }

    private func resume(_ row: PendingApproval, _ decision: ApprovalDecision) async {
        guard let runs else {
            log("approvals: resume skipped no runner")
            return
        }
        do {
            try await runs.resume(runID: row.runID, decision: decision, executionID: row.executionID)
        } catch let error as ActionError {
            log("approvals: resume failed code=\(error.code)")
        } catch {
            log("approvals: resume failed store")
        }
    }

    /// Updates the message of `row` in `channel`; a failure is logged and changes nothing.
    func update(_ row: PendingApproval, channel: ApprovalChannelRecord, outcome: ApprovalMessageOutcome) async {
        guard let implementation = channels[channel.kind] else { return }
        let flowName = await (try? flows.flow(id: row.flowID))?.name ?? "Sereno"
        do {
            try await implementation.update(
                message(row, reference: row.messageRef, flowName: flowName, channel: channel), outcome: outcome
            )
        } catch {
            log("approvals: update failed kind=\(channel.kind.rawValue)")
        }
    }

    func message(
        _ row: PendingApproval,
        reference: JSONValue?,
        flowName: String,
        channel: ApprovalChannelRecord
    ) -> ApprovalMessage {
        ApprovalMessage(
            approvalID: row.id, messageRef: reference, title: row.renderedTitle, body: row.renderedBody,
            labels: row.labels, flowName: flowName, channel: channel, requestedAt: row.requestedAt,
            expiresAt: row.expiresAt
        )
    }

    /// Sends an only-to-the-clicker reply through the channel of `kind` (Slack's `response_url`); logged on failure.
    func replyEphemerally(
        _ reply: ApprovalEphemeralReply, replyRef: JSONValue, kind: ApprovalChannelRecord.Kind
    ) async {
        do {
            try await channels[kind]?.replyEphemerally(reply, replyRef: replyRef)
        } catch {
            log("approvals: reply failed kind=\(kind.rawValue)")
        }
    }
}
