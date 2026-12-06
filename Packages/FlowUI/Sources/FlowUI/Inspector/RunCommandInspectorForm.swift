// RunCommandInspectorForm — the Run Command form (D-166, ADR 0042 §2, §5): the Command popup of Ready commands
// with its ⓘ, the header description or the status line, one row per declared parameter (control by type, help
// from the header, the parameter's rule problems), keys the header lacks with Remove, and the Output line. The
// words and checks are `RunCommandForm`'s; the catalog is `AppModel.commandCatalog`.

import FlowEngine
import SwiftUI

struct RunCommandInspectorForm: View {
    let action: Action
    let document: EditorDocument
    let model: AppModel?
    let environment: InspectorFormEnvironment
    var onVisibility: (String, Bool) -> Void = { _, _ in }
    /// Parameters whose `{{ }}` button is on while their value is still a literal.
    @State private var templateRows: Set<String> = []

    private var config: [String: JSONValue] {
        document.action(id: action.id)?.config ?? action.config
    }

    private var slug: String {
        RunCommandForm.slug(config)
    }

    private var catalog: CommandCatalogSnapshot? {
        model?.commandCatalog
    }

    private var listing: CommandListing? {
        catalog?.command(slug)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            commandRow
            if !slug.isEmpty {
                parameters
                if let spec = listing?.spec {
                    LabeledRow("Output") {
                        Text(RunCommandForm.outputLine(spec.output))
                            .font(DesignTokens.Typography.body)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .task { await model?.reloadCommandCatalog() }
    }

    // MARK: - Command

    private var commandRow: some View {
        let choices = RunCommandForm.choices(catalog)
        var items = choices.map { PopupItem($0.slug, title: $0.name, detail: $0.slug) }
        let chosenIsReady = choices.contains { $0.slug == slug }
        if !slug.isEmpty, !chosenIsReady {
            items.insert(PopupItem(slug, title: slug, detail: catalog?.status(of: slug).word), at: 0)
        }
        let disabled = items.isEmpty && catalog != nil
        let status = RunCommandForm.statusLine(slug: slug, catalog: catalog)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text("Command")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Image(systemName: "info.circle")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .help(RunCommandForm.tooltip)
                        .accessibilityLabel(RunCommandForm.tooltip)
                }
                .frame(width: LabeledRow<EmptyView>.labelWidth, alignment: LabeledRow<EmptyView>.labelAlignment)
                PopupButton(
                    selection: Binding(get: { slug.isEmpty ? nil : slug }, set: { new in
                        guard let new, new != slug else { return }
                        document.setConfig(action.id, key: "command", .string(new))
                    }),
                    items: items,
                    placeholder: disabled ? RunCommandForm.noScripts : "Choose…",
                    actions: [PopupAction(RunCommandForm.openSettingsAction) { model?.showCommandsSettings() }],
                    accessibilityLabel: "Command"
                )
                .disabled(disabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            Group {
                if disabled, slug.isEmpty {
                    linkLine(RunCommandForm.noScriptsLine, link: RunCommandForm.openSettingsLink, warning: false)
                } else if let status {
                    linkLine(status.text, link: status.link, warning: true)
                } else if let description = listing?.spec?.description, !description.isEmpty {
                    Text(description)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                InspectorFieldProblems(problems: environment.problems.messages(forKeys: ["command"]))
            }
            .padding(.leading, InspectorMetrics.controlInset)
        }
        .tracked("command", onVisibility)
    }

    private func linkLine(_ text: String, link: String, warning: Bool) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if warning {
                InspectorProblemText(problem: InspectorProblem(
                    text, .warning, fieldKey: "command", placement: .byControl, id: "command:status"
                ))
            } else {
                Text(text)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(link) { model?.showCommandsSettings() }
                .buttonStyle(.plain)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.accent)
        }
    }

    // MARK: - Parameters

    @ViewBuilder
    private var parameters: some View {
        if let spec = listing?.spec {
            let problems = RunCommandForm.problems(spec: spec, config: config)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                Text("Parameters")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .padding(.top, DesignTokens.Spacing.sp1)
                if spec.params.isEmpty {
                    Text(RunCommandForm.noParameters)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                ForEach(spec.params) { param in
                    paramRow(param, problems: problems.filter { $0.parameter == param.id && !$0.isUndeclared })
                }
                ForEach(problems.filter(\.isUndeclared)) { problem in
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                        InspectorProblemText(problem: inspectorProblem(problem))
                        Spacer(minLength: 0)
                        Button(RunCommandForm.removeKey) { setParam(problem.parameter, nil) }
                            .buttonStyle(.plain)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.accent)
                    }
                }
                InspectorFieldProblems(problems: engineParamProblems)
            }
            .tracked("params", onVisibility)
        } else if let field = ActionSchemas.fields(for: .runCommand).first(where: { $0.key == "params" }) {
            // No readable header (missing, invalid or not read yet): the stored values as plain key/value rows.
            InspectorFieldRow(field: field, actionID: action.id, document: document, environment: environment)
                .tracked("params", onVisibility)
        }
    }

    /// The engine's own findings on `params` (wrong kinds, bad ids); the credential finding is drawn on its row.
    private var engineParamProblems: [InspectorProblem] {
        environment.problems.messages(forKeys: ["params"]).filter {
            !$0.text.lowercased().contains(RunCommandConfig.credentialMessage.lowercased())
        }
    }

    private func inspectorProblem(_ problem: RunCommandForm.ParamProblem) -> InspectorProblem {
        InspectorProblem(
            problem.text, problem.severity == .error ? .error : .warning, fieldKey: "params", placement: .byControl,
            id: "command:param:\(problem.id)"
        )
    }

    private func paramRow(_ param: CommandParam, problems: [RunCommandForm.ParamProblem]) -> some View {
        let value = RunCommandForm.params(config)[param.id]
        let asTemplate = param.type == .string || RunCommandForm.isTemplate(value) || templateRows.contains(param.id)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            StackedRow(RunCommandForm.label(param.id)) {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    if asTemplate {
                        InspectorTemplateField(
                            label: RunCommandForm.label(param.id),
                            text: Binding(
                                get: { value.map(Self.text) ?? "" },
                                set: { setParam(param.id, $0.isEmpty ? nil : .string($0)) }
                            ),
                            context: environment.context,
                            placeholder: param.defaultValue.map(Self.text),
                            isInvalid: problems.contains { $0.severity == .error },
                            controller: environment.controllers.controller(for: "params.\(param.id)")
                        )
                    } else {
                        literalControl(param, value: value)
                    }
                    if param.type != .string {
                        TemplateToggleButton(isOn: asTemplate) { toggleTemplate(param, value: value) }
                    }
                }
            }
            Text(RunCommandForm.help(param))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            if RunCommandForm.isTemplate(value) {
                Text(RunCommandForm.templateHelp)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            InspectorFieldProblems(problems: problems.map(inspectorProblem))
        }
    }

    @ViewBuilder
    private func literalControl(_ param: CommandParam, value: JSONValue?) -> some View {
        let label = RunCommandForm.label(param.id)
        switch param.type {
        case .integer, .number:
            NumberFieldControl(
                label,
                value: Binding(
                    get: { value?.doubleValue ?? value?.stringValue.flatMap(Double.init) },
                    set: { setParam(param.id, $0.map(JSONValue.number)) }
                ),
                placeholder: param.defaultValue.map(Self.text) ?? ""
            )
        case .boolean:
            AccentSwitch(
                label,
                isOn: Binding(
                    get: { value?.boolValue ?? (value?.stringValue == "true") || param.defaultValue == .bool(true) },
                    set: { setParam(param.id, .bool($0)) }
                )
            )
        case let .enumeration(members):
            PopupButton(
                selection: Binding(
                    get: { value?.stringValue ?? param.defaultValue?.stringValue },
                    set: { setParam(param.id, $0.map(JSONValue.string)) }
                ),
                items: members.map { PopupItem($0, title: $0) },
                accessibilityLabel: label
            )
        case .string:
            EmptyView()
        }
    }

    private func toggleTemplate(_ param: CommandParam, value: JSONValue?) {
        if RunCommandForm.isTemplate(value) || templateRows.contains(param.id) {
            templateRows.remove(param.id)
            if RunCommandForm.isTemplate(value) {
                setParam(param.id, nil)
            }
        } else {
            templateRows.insert(param.id)
        }
    }

    private func setParam(_ id: String, _ value: JSONValue?) {
        var next = RunCommandForm.params(config)
        next[id] = value
        document.setConfig(action.id, field: "params.\(id)", ["params": next.isEmpty ? JSONValue?.none : .object(next)])
    }

    /// A stored value as editable text.
    static func text(_ value: JSONValue) -> String {
        switch value {
        case let .string(text): text
        case let .number(number): CommandArguments.decimalText(number)
        case let .bool(flag): flag ? "true" : "false"
        default: ""
        }
    }
}

private extension View {
    func tracked(_ id: String, _ report: @escaping (String, Bool) -> Void) -> some View {
        self.id(id).onScrollVisibilityChange(threshold: 0.5) { report(id, $0) }
    }
}

#Preview("Run Command inspector") {
    let document = InspectorPreviewData.document(selecting: [])
    let action = Action(
        slug: "speed_test", type: .runCommand, name: "Speed test",
        config: ["command": "ookla_speedtest", "params": ["server_id": 1234]]
    )
    ControlPreviewPair {
        RunCommandInspectorForm(
            action: action, document: document, model: nil,
            environment: InspectorFormEnvironment(
                context: TemplateContext.make(
                    flow: document.flow, action: action.slug, samples: [:], credentialNames: []
                ),
                devices: [], credentialNames: [], flows: [],
                problems: InspectorProblems(issues: [], action: action.slug, type: .runCommand, config: action.config),
                controllers: TemplateControllers(), onNewCredential: {}, copyText: { _ in },
                viewState: InspectorViewState()
            )
        )
        .frame(width: DesignTokens.Metrics.inspectorWidth)
    }
}
