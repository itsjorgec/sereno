// RunsModel+Approvals — waiting runs in the drawer (D-145): what each run's Approval asked (time left, the asked
// line, the decided step's summary), "Cancel run…" with its confirm, and the Approval footers on the canvas overlay
// (D-142 "Run view").

import FlowEngine
import FlowServices
import Foundation

public extension RunsModel {
    /// Reads what the Approval of each of `runs` asked, for the waiting ones and those an Approval ran in. Runs with
    /// no Approval are not asked about.
    internal func loadApprovals(for runs: [Run]) {
        guard !isStatic else { return }
        let ids = runs.filter { run in
            run.status == .waiting || rows.first { $0.id == run.id }?.actionTypes.contains(.approval) == true
        }.map(\.id)
        guard !ids.isEmpty else { return }
        let runtime = app.runtime
        let previous = approvalsTask
        approvalsTask = Task { [weak self] in
            await previous?.value
            for id in ids {
                let summary = try? await runtime.approvalSummary(runID: id)
                self?.setApproval(summary, for: id)
            }
        }
    }

    /// `approvalsChanged`: a question was asked, answered, timed out or cancelled. The waiting rows and the selected
    /// run read their summaries again.
    internal func approvalsChanged() {
        let waiting = rows.filter { $0.run.status == .waiting || $0.id == selectedRunID }.map(\.run)
        loadApprovals(for: waiting)
        if selectedRow != nil {
            refreshExecutions()
        }
    }

    internal func setApproval(_ summary: ApprovalSummary?, for id: RunID) {
        guard approvals[id] != summary else { return }
        approvals[id] = summary
        if id == selectedRunID {
            updateOverlay()
        }
    }

    // MARK: - Words

    /// The run row's secondary line: "Waiting for This Mac · 8 min left" while it waits, "Cancelled · waited
    /// 6 min" after a cancel (D-145); `nil` for the usual "<trigger> · <duration>".
    func approvalLine(for row: RunRow) -> String? {
        let summary = approvals[row.id]
        switch row.run.status {
        case .waiting:
            guard let summary else { return "Waiting for an answer" }
            return ApprovalRunText.waitingLine(
                channel: ApprovalRunText.channelName(summary), expiresAt: summary.expiresAt, now: now
            )
        case .aborted where row.run.error?.code == WaitingRunCancellation.cancelled.rawValue:
            return summary.flatMap(ApprovalRunText.cancelledRow)
        default:
            return nil
        }
    }

    /// The Steps pane's duration column for a waiting step: "8 min left" (D-145).
    func timeLeft(for step: RunStep) -> String? {
        guard step.execution.status == .waiting, let summary = approvals[step.execution.runID] else { return nil }
        return ApprovalRunText.timeLeftText(until: summary.expiresAt, now: now)
    }

    /// The Output tab's line for an Approval step: the asked line while it waits, the decision once decided.
    func approvalOutputLine(for step: RunStep) -> String? {
        let summary = approvals[step.execution.runID]
        if step.execution.status == .waiting {
            guard let summary else { return nil }
            return ApprovalRunText.askedLine(
                channel: ApprovalRunText.channelName(summary), requestedAt: summary.requestedAt,
                expiresAt: summary.expiresAt, now: now, calendar: calendar
            )
        }
        return ApprovalRunText.decisionLine(execution: step.execution, summary: summary, now: now, calendar: calendar)
    }

    // MARK: - Cancel run… (D-145)

    /// Whether the run can be cancelled from the drawer: only a waiting run.
    func canCancel(_ id: RunID) -> Bool {
        rows.first { $0.id == id }?.run.status == .waiting
    }

    /// "Cancel run…" (Event pane header, a waiting row's context menu): selects the run and shows the confirm.
    func requestCancel(_ id: RunID) {
        guard canCancel(id) else { return }
        if selectedRunID != id {
            select(id)
        }
        pendingCancel = id
    }

    /// "Keep waiting" (or ⎋): nothing changes.
    func dismissCancel() {
        pendingCancel = nil
    }

    /// The red "Cancel run": the question is withdrawn and the run ends aborted with `cancelled`.
    func confirmCancel() {
        guard let id = pendingCancel else { return }
        pendingCancel = nil
        let runtime = app.runtime
        Task { [weak self] in
            do {
                try await runtime.cancelApproval(runID: id)
            } catch {
                self?.app.report(error, doing: "cancel the run")
            }
        }
    }

    /// The confirm's message: "The question in Home alerts is withdrawn and “Porch light guard” stops at “Was that
    /// you?”. Nothing after it runs."
    var cancelMessage: String {
        guard let id = pendingCancel, let row = rows.first(where: { $0.id == id }) else { return "" }
        let flow = flow(of: row.run)
        let step = id == selectedRunID ? steps.last(where: { $0.execution.status == .waiting })?.name : nil
        let approval = flow?.actions.first { $0.type == .approval }?.name
        return ApprovalRunText.cancelMessage(
            channel: ApprovalRunText.channelName(approvals[id]),
            flow: flow?.name ?? "This Flow",
            step: step ?? approval ?? ActionType.approval.label
        )
    }
}

/// Adds the Approval footers to a run overlay (D-142 "Run view"). Pure.
public enum RunApprovals {
    /// Each Approval node that executed gets its footer words; a step a cancel ended reads "Cancelled" in place of
    /// its error (the cancel is not a failure of the node).
    public static func annotate(
        _ overlay: inout CanvasRunOverlay, executions: [ActionExecution], flow: Flow, summary: ApprovalSummary?,
        at time: (now: Date, calendar: Calendar)
    ) {
        let resolver = SlugResolver(flow: flow)
        let ordered = RunPathHighlighter.chronological(executions.filter { $0.runID == overlay.runID })
        for execution in ordered where execution.actionType == .approval {
            guard let slug = resolver.slug(of: execution), var node = overlay.nodes[slug] else { continue }
            let mine = summary?.executionID == execution.id ? summary : nil
            node.note = ApprovalRunText.canvasFooter(
                execution: execution, summary: mine, now: time.now, calendar: time.calendar
            )
            if ApprovalRunText.cancellationCode(of: execution) != nil {
                node.error = nil
            }
            overlay.nodes[slug] = node
        }
    }
}
