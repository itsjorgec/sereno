// ApprovalExecutor — the Approval action (ADR 0040 §2, §3, A9): render the question, post it through the channel, write
// the pending row, return `.suspended`. The work is the coordinator's (`ApprovalCoordinator.ask`); this type is the
// runner's seam. `ApprovalPreviewExecutor` is what "Test this action" runs: it renders and sends nothing (D-143).

import FlowEngine
import FlowStore
import Foundation

/// Executes `approval` actions. Codes: `invalid_config` (no text, a bad timeout, a label over 24 characters, no
/// responder on a remote channel), `credential_misuse`, `approval_channel_unknown`, `approval_channel_error` (the
/// channel is off or could not be reached; the `error` port per `on_error`), `too_many_pending` (32 per Flow, 256 per
/// Mac). On success the run pauses `waiting` until the coordinator resumes it.
public struct ApprovalExecutor: ActionExecutor {
    let coordinator: ApprovalCoordinator

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        try await .suspended(coordinator.ask(input))
    }
}

/// "Test this action" for an Approval (D-143 "Preview · not sent"): renders the question exactly as a run would and
/// returns, on `approved`, the emitted shape with `decision: "approved"` plus a `preview` object
/// (`title`, `body`, `labels`, `flow_name`, `channel`, `footer`) for the inspector. Nothing is posted and no row is
/// written.
struct ApprovalPreviewExecutor: ActionExecutor {
    let channels: ApprovalChannelRepository
    let clock: any SchedulerClock

    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let config = try ApprovalRendering.config(input.action.config)
        let text = try ApprovalRendering.render(config, context: input.context)
        let timeout = try config.timeoutSeconds(context: input.context)
        let channel = try? await channels.channel(slug: config.channel)
        let now = await clock.now
        var event = ApprovalDecision(
            outcome: .approved, decidedBy: .mac, decidedAt: now, waitedMilliseconds: 0, channel: config.channel
        ).event
        if case var .object(members) = event {
            members["preview"] = [
                "title": text.title.map(JSONValue.string) ?? .null,
                "body": text.body.map(JSONValue.string) ?? .null,
                "labels": ["approve": .string(text.labels.approve), "deny": .string(text.labels.deny)],
                "flow_name": .string(input.flow.name),
                "channel": .string(channel?.name ?? config.channel),
                "footer": .string(ApprovalWording().openFooter(flowName: input.flow.name, timeout: timeout)),
            ]
            event = .object(members)
        }
        return ExecutionResult(output: event, port: .approved)
    }
}

/// The rendered text of a question.
struct ApprovalText: Sendable, Hashable {
    var title: String?
    var body: String?
    var labels: PendingApproval.Labels
}

/// Config decoding and rendering shared by the executor and the preview (ADR 0040 §2 rules, each a test).
enum ApprovalRendering {
    /// The typed config, or `invalid_config` naming the fields.
    static func config(_ raw: [String: JSONValue]) throws -> ApprovalConfig {
        let issues = ApprovalConfig.issues(in: raw)
        guard issues.isEmpty, let config = ApprovalConfig(config: raw) else {
            let detail = issues.map { "\($0.field): \($0.message)" }.joined(separator: " ")
            throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: detail)
        }
        return config
    }

    /// Renders title, body and labels. Text over 2,000 characters is cut with "…"; a rendered label over 24
    /// characters is `invalid_config`; a `$credential:` placeholder anywhere is `credential_misuse`; no text at all
    /// is `invalid_config`.
    static func render(_ config: ApprovalConfig, context: [String: JSONValue]) throws -> ApprovalText {
        let title = try text(config.title, field: "title", context: context)
        let body = try text(config.body, field: "body", context: context)
        guard !((title ?? "") + (body ?? "")).allSatisfy(\.isWhitespace) else {
            throw ActionError(
                code: ActionError.RunnerCode.invalidConfig, message: "title: an approval needs a title or a body."
            )
        }
        let approve = try label(config.labels.approve, field: "labels.approve", fallback: "Approve", context: context)
        let deny = try label(config.labels.deny, field: "labels.deny", fallback: "Deny", context: context)
        return ApprovalText(title: title, body: body, labels: PendingApproval.Labels(approve: approve, deny: deny))
    }

    private static func text(_ field: TemplateField?, field name: String, context: [String: JSONValue]) throws
        -> String?
    {
        guard let field else { return nil }
        let rendered = try NotifyExecutor.text(of: Template.render(field.raw, context: context))
        try refuseCredentials(rendered, field: name)
        guard !rendered.allSatisfy(\.isWhitespace) else { return nil }
        guard rendered.count > ApprovalConfig.textLimit else { return rendered }
        return String(rendered.prefix(ApprovalConfig.textLimit - 1)) + "…"
    }

    private static func label(
        _ field: TemplateField, field name: String, fallback: String, context: [String: JSONValue]
    ) throws -> String {
        let rendered = try NotifyExecutor.text(of: Template.render(field.raw, context: context))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try refuseCredentials(rendered, field: name)
        guard !rendered.isEmpty else { return fallback }
        guard rendered.count <= ApprovalConfig.labelLimit else {
            throw ActionError(
                code: ActionError.RunnerCode.invalidConfig,
                message: "\(name): must be at most \(ApprovalConfig.labelLimit) characters."
            )
        }
        return rendered
    }

    private static func refuseCredentials(_ text: String, field: String) throws {
        if CredentialPlaceholderScanner.contains(text) {
            throw ActionError(
                code: Approvals.Code.credentialMisuse,
                message: "\(field) holds a credential; an approval question cannot carry credentials."
            )
        }
    }
}
