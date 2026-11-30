// ApprovalInspectorForm — the Approval inspector's CONFIGURATION (D-143): the top line when a Flow waits for this
// one, Channel (popup with "Set up channels…" and the channel's warning line), Title, Body, Wait for, If no answer
// (segments with the Approve warning), Who can answer (the This Mac line, or chips of vendor ids), and Buttons (two
// fields on one line). Rows that are plain fields go through `InspectorFieldRow`; the per-Mac checks are
// `ApprovalForm`'s.

import FlowEngine
import FlowServices
import FlowStore
import SwiftUI

struct ApprovalInspectorForm: View {
    let action: Action
    let document: EditorDocument
    let model: AppModel?
    let environment: InspectorFormEnvironment
    /// A row scrolled in or out of view, by field id (the top line's "Jump to first ›", D-137).
    var onVisibility: (String, Bool) -> Void = { _, _ in }
    @State private var readiness: ApprovalChannelReadiness?

    private var config: [String: JSONValue] {
        document.action(id: action.id)?.config ?? action.config
    }

    private var choices: [ApprovalChannelChoice] {
        ApprovalForm.choices(model?.approvalChannels)
    }

    private var slug: String {
        ApprovalForm.channelSlug(config)
    }

    private var chosen: ApprovalChannelChoice? {
        choices.first { $0.slug == slug }
    }

    private var record: ApprovalChannelRecord? {
        model?.approvalChannels?.first { $0.slug == slug }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            waitedFlowLine
            channelRow
            row("title", extra: textProblems("title"))
            row("body", extra: textProblems("body"))
            row("timeout")
            onTimeoutRow
            respondersRow
            buttonsRow
        }
        .task(id: ReadinessKey(slug: slug, record: record, revision: model?.approvalsRevision ?? 0)) {
            readiness = nil
            guard let record, let runtime = model?.runtime else { return }
            readiness = await runtime.approvalChannelReadiness(record)
        }
    }

    private struct ReadinessKey: Hashable {
        var slug: String
        var record: ApprovalChannelRecord?
        /// Bumped on every `approvalsChanged` (a public URL or port change leaves the record as it was).
        var revision: Int
    }

    // MARK: - Rows

    /// The schema row for `key`, its help replaced when `replacesHelp`.
    static func field(_ key: String, help: String? = nil, replacesHelp: Bool = false) -> FieldSchema? {
        guard var field = ActionSchemas.fields(for: .approval).first(where: { $0.key == key }) else { return nil }
        if replacesHelp {
            field.help = help
        }
        return field
    }

    /// A plain row of the schema, with any extra lines the per-Mac checks add under it.
    @ViewBuilder
    private func row(_ key: String, field: FieldSchema? = nil, extra: [InspectorProblem] = []) -> some View {
        if let field = field ?? Self.field(key) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                InspectorFieldRow(field: field, actionID: action.id, document: document, environment: environment)
                InspectorFieldProblems(problems: extra)
            }
            .tracked(field.id, onVisibility)
        }
    }

    /// D-143 top line: "“Bedtime” runs this Flow and waits 30 s for it. … Open “Bedtime” ›".
    @ViewBuilder
    private var waitedFlowLine: some View {
        let callers = ApprovalForm.waitingCallers(of: document.flow, among: model?.currentFlows ?? [])
        if let text = ApprovalForm.waitedFlowLine(callers), let first = callers.first {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                InspectorProblemText(
                    problem: InspectorProblem(text, .warning, id: "approval:waited-flow"), showsSymbol: true
                )
                Spacer(minLength: 0)
                Button(ApprovalForm.openCaller(first)) { model?.open(first.flowID) }
                    .buttonStyle(.plain)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .padding(.vertical, DesignTokens.Spacing.sp1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                DesignTokens.Colors.warningSoft,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
        }
    }

    private var channelRow: some View {
        let unknown = chosen == nil
        var items = choices.map { PopupItem($0.slug, title: $0.name, detail: $0.secondary) }
        if unknown {
            items.insert(PopupItem(slug, title: slug, detail: "not on this Mac"), at: 0)
        }
        let line = ApprovalForm.channelLine(
            slug: slug, choices: choices, loaded: model?.approvalChannels != nil, readiness: readiness
        )
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            LabeledRow("Channel") {
                PopupButton(
                    selection: Binding(get: { slug }, set: { new in
                        guard let new, new != slug else { return }
                        document.setConfig(action.id, key: "channel", .string(new))
                    }),
                    items: items,
                    actions: [PopupAction(ApprovalForm.setUpChannels) { model?.showApprovalChannelsSettings() }],
                    accessibilityLabel: "Channel"
                )
            }
            InspectorFieldProblems(problems: environment.problems.messages(forKeys: ["channel"]))
                .padding(.leading, InspectorMetrics.controlInset)
            if let line {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
                    InspectorProblemText(problem: InspectorProblem(
                        line.text, .warning, fieldKey: "channel", placement: .byControl, id: "approval:channel"
                    ))
                    if line.offersSetUp {
                        Button(ApprovalForm.setItUp) { model?.showApprovalChannelsSettings() }
                            .buttonStyle(.plain)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.accent)
                    }
                }
                .padding(.leading, InspectorMetrics.controlInset)
            }
        }
        .tracked("channel", onVisibility)
    }

    /// If no answer: the segments, then Deny's help or Approve's `warning` (D-143).
    private var onTimeoutRow: some View {
        let approves = ApprovalConfig.onTimeout(in: config) == .approved
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            row("on_timeout", field: Self.field("on_timeout", replacesHelp: true))
            Group {
                if approves {
                    InspectorProblemText(problem: InspectorProblem(
                        ApprovalForm.approveWarning, .warning, fieldKey: "on_timeout", placement: .byControl,
                        id: "approval:approve-on-timeout"
                    ))
                } else {
                    Text(ApprovalForm.denyHelp)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, InspectorMetrics.controlInset)
        }
    }

    /// Who can answer: the fixed line on This Mac, else the chips of vendor ids with their help and checks.
    @ViewBuilder
    private var respondersRow: some View {
        if chosen?.kind ?? (slug == ApprovalConfig.macChannel ? .mac : nil) == .mac {
            LabeledRow("Who can answer") {
                Text(ApprovalForm.macResponders)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tracked("responders", onVisibility)
        } else {
            let own = ApprovalForm.responders(config)
            let kind = chosen?.kind ?? .slack
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                StackedRow("Who can answer") {
                    ChipsControl(
                        "Who can answer",
                        items: Binding(get: { own }, set: { ids in
                            document.setConfig(
                                action.id, key: "responders", ids.isEmpty ? nil : .array(ids.map(JSONValue.string))
                            )
                        }),
                        placeholder: ApprovalForm.responderPlaceholder(kind)
                    )
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                }
                InspectorFieldProblems(problems: environment.problems
                    .messages(forKeys: ["responders"]) + responderProblems(
                        own: own,
                        kind: kind
                    ))
                if let help = ApprovalForm.respondersHelp(own: own, channel: chosen?.responders ?? []) {
                    Text(help)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tracked("responders", onVisibility)
        }
    }

    private func responderProblems(own: [String], kind: ApprovalChannelRecord.Kind) -> [InspectorProblem] {
        var problems: [InspectorProblem] = []
        if own.isEmpty, let chosen, chosen.responders.isEmpty {
            problems.append(InspectorProblem(
                ApprovalForm.noResponders, .error, fieldKey: "responders", placement: .byControl,
                id: "approval:no-responders"
            ))
        }
        if let shape = ApprovalForm.responderShapeWarning(own, kind: kind) {
            problems.append(InspectorProblem(
                shape, .warning, fieldKey: "responders", placement: .byControl, id: "approval:responder-shape"
            ))
        }
        return problems
    }

    /// Buttons: two template fields on one line, placeholders "Approve" and "Deny" (D-143).
    private var buttonsRow: some View {
        let labels = config["labels"]?.objectValue ?? [:]
        func binding(_ key: String) -> Binding<String> {
            Binding(get: { labels[key]?.stringValue ?? "" }, set: { text in
                var next = config["labels"]?.objectValue ?? [:]
                next[key] = text.isEmpty ? nil : .string(text)
                document.setConfig(action.id, field: "labels", ["labels": next.isEmpty ? nil : .object(next)])
            })
        }
        let engine = environment.problems.messages(forKeys: ["labels"])
        var seen = Set<String>()
        let unique = engine.filter { seen.insert($0.text).inserted }
        let credential = ["approve", "deny"].contains { ApprovalForm.namesCredential(labels[$0]?.stringValue ?? "") }
        let extra = credential ? [InspectorProblem(
            ApprovalForm.credential, .error, fieldKey: "labels", placement: .byControl, id: "approval:labels-credential"
        )] : []
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            StackedRow("Buttons") {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    InspectorTemplateField(
                        label: "Approve button", text: binding("approve"), context: environment.context,
                        placeholder: "Approve", isInvalid: !unique.isEmpty || credential,
                        controller: environment.controllers.controller(for: "labels.approve")
                    )
                    InspectorTemplateField(
                        label: "Deny button", text: binding("deny"), context: environment.context,
                        placeholder: "Deny", isInvalid: !unique.isEmpty || credential,
                        controller: environment.controllers.controller(for: "labels.deny")
                    )
                }
            }
            InspectorFieldProblems(problems: unique + extra)
        }
        .tracked("labels", onVisibility)
    }

    /// Title or Body: a credential reference (`danger`) or text past 2,000 characters (`warning`).
    private func textProblems(_ key: String) -> [InspectorProblem] {
        let text = config[key]?.stringValue ?? ""
        var problems: [InspectorProblem] = []
        if ApprovalForm.namesCredential(text) {
            problems.append(InspectorProblem(
                ApprovalForm.credential, .error, fieldKey: key, placement: .byControl, id: "approval:\(key)-credential"
            ))
        }
        if ApprovalForm.isTooLong(text) {
            problems.append(InspectorProblem(
                ApprovalForm.tooLong, .warning, fieldKey: key, placement: .byControl, id: "approval:\(key)-length"
            ))
        }
        return problems
    }
}

private extension View {
    /// Scroll target and visibility report for one row (`ActionInspector.jump`, D-137).
    func tracked(_ id: String, _ report: @escaping (String, Bool) -> Void) -> some View {
        self.id(id).onScrollVisibilityChange(threshold: 0.5) { report(id, $0) }
    }
}

#Preview("Approval inspector") {
    let document = InspectorPreviewData.document(selecting: [])
    let action = Action(
        slug: "was_that_you", type: .approval, name: "Was that you?",
        config: ["title": "Was that you?", "on_timeout": "approved"]
    )
    ControlPreviewPair {
        ApprovalInspectorForm(
            action: action, document: document, model: nil,
            environment: InspectorFormEnvironment(
                context: TemplateContext.make(
                    flow: document.flow, action: action.slug, samples: [:], credentialNames: []
                ),
                devices: [], credentialNames: [], flows: [],
                problems: InspectorProblems(issues: [], action: action.slug, type: .approval, config: action.config),
                controllers: TemplateControllers(), onNewCredential: {}, copyText: { _ in },
                viewState: InspectorViewState()
            )
        )
        .frame(width: DesignTokens.Metrics.inspectorWidth)
    }
}
