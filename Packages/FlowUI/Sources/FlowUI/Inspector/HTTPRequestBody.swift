// HTTPRequestBody — the HTTP Request node's inspector body (D-138, mockup 09 A): the request bar (Method joined to
// the URL), then the tabs Params · Headers · Body · Auth · Settings. Every row still comes from the schema
// (`FieldSchema.httpPlacement`, `HTTPRequestLayout`) through `InspectorFieldRow`; Params and Headers are the
// key/value grid, Auth writes Headers or Params (`HTTPAuth`), Settings holds On error, Retry and Timeout too.
// ⌘⌥← / ⌘⌥→ move between tabs.

import FlowEngine
import SwiftUI

struct HTTPRequestBody: View {
    let action: Action
    let document: EditorDocument
    let environment: InspectorFormEnvironment
    @Binding var tab: HTTPTab

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            HTTPRequestBar(action: action, document: document, environment: environment)
            HTTPTabStrip(
                selection: $tab, config: action.config, problems: environment.problems,
                unticked: { untickedCount(in: $0) }
            )
            content
        }
        .background(tabKeys)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            switch tab {
            case .auth:
                HTTPAuthPanel(action: action, document: document, environment: environment)
            case .settings:
                OnErrorRow(document: document, actionID: action.id)
                commonProblems(["on_error", "retry"])
                TimeoutRow(document: document, actionID: action.id)
                commonProblems(["timeout_seconds"])
                rows(in: .settings)
            default:
                rows(in: tab)
            }
        }
        .id(tab)
    }

    private func rows(in tab: HTTPTab) -> some View {
        ForEach(HTTPRequestLayout.fields(in: tab, config: action.config)) { field in
            InspectorFieldRow(field: field, actionID: action.id, document: document, environment: environment)
                .id(field.id)
        }
    }

    private func commonProblems(_ keys: [String]) -> some View {
        InspectorFieldProblems(problems: environment.problems.messages(forKeys: keys))
            .padding(.leading, InspectorMetrics.controlInset)
    }

    private func untickedCount(in tab: HTTPTab) -> Int {
        let key = tab == .params ? "query" : tab == .headers ? "headers" : nil
        guard let key else { return 0 }
        return environment.viewState.rows(for: action.id, field: key, stored: action.config[key]).untickedCount
    }

    /// ⌘⌥← / ⌘⌥→: the previous / next tab (D-138; free in the DESIGN §7 map).
    private var tabKeys: some View {
        ZStack {
            Button("Previous tab") { tab = HTTPRequestLayout.tab(after: tab, step: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Next tab") { tab = HTTPRequestLayout.tab(after: tab, step: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// Method (84 pt) and URL on one line; the URL keeps its template editor and autocomplete, and its one problem line
/// sits under the bar.
struct HTTPRequestBar: View {
    let action: Action
    let document: EditorDocument
    let environment: InspectorFormEnvironment

    private var fields: [FieldSchema] {
        HTTPRequestLayout.barFields(config: action.config)
    }

    var body: some View {
        let method = fields.first { $0.key == "method" }
        let url = fields.first { $0.key == "url" }
        let problems = environment.problems.messages(forKeys: fields.flatMap(\.writtenKeys))
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                if let method {
                    SelectControl(method.label, options: method.kind.options, selection: binding(method))
                        .frame(width: DesignTokens.Metrics.inspectorMethodWidth)
                }
                if let url {
                    InspectorTemplateField(
                        label: url.label, text: binding(url), context: environment.context,
                        placeholder: url.placeholder, isInvalid: problems.contains { $0.severity != .note },
                        controller: environment.controllers.controller(for: url.id)
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Request")
            InspectorFieldProblems(problems: problems)
        }
        .id(url?.id ?? "url")
    }

    private func binding(_ field: FieldSchema) -> Binding<String> {
        Binding(
            get: { InspectorFieldCoding.text(field, in: document.action(id: action.id)?.config ?? [:]) },
            set: { text in
                document.setConfig(action.id, field: field.key, InspectorFieldCoding.edits(forText: text, field: field))
            }
        )
    }
}

/// Params · Headers · Body · Auth · Settings with counts and a red dot on a tab holding a problem (D-138).
struct HTTPTabStrip: View {
    @Binding var selection: HTTPTab
    let config: [String: JSONValue]
    let problems: InspectorProblems
    let unticked: (HTTPTab) -> Int

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp4) {
            ForEach(HTTPTab.allCases) { tab in
                let isSelected = tab == selection
                let title = HTTPRequestLayout.title(of: tab, config: config, unticked: unticked(tab))
                let flagged = problems.hasProblem(inKeys: HTTPRequestLayout.keys(in: tab))
                Button { selection = tab } label: {
                    HStack(spacing: DesignTokens.Spacing.sp1) {
                        Text(title)
                            .font(DesignTokens.Typography.ui(
                                DesignTokens.Typography.fsMD,
                                weight: isSelected ? DesignTokens.Typography.weightMedium
                                    : DesignTokens.Typography.weightRegular
                            ))
                            .foregroundStyle(isSelected ? DesignTokens.Colors.textPrimary
                                : DesignTokens.Colors.textSecondary)
                            .lineLimit(1)
                        if flagged {
                            Circle().fill(DesignTokens.Colors.danger)
                                .frame(
                                    width: DesignTokens.Metrics.inspectorTabDot,
                                    height: DesignTokens.Metrics.inspectorTabDot
                                )
                        }
                    }
                    .frame(height: DesignTokens.Metrics.inspectorTabHeight)
                    .overlay(alignment: .bottom) {
                        (isSelected ? DesignTokens.Colors.accent : .clear)
                            .frame(height: DesignTokens.Metrics.edgeWidth)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(flagged ? "\(title), has a problem" : title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(tab == selection ? "" : "⌘⌥← / ⌘⌥→ switch tabs")
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) {
            DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Request tabs")
    }
}

/// The Auth tab (D-138): which credential is sent and how. It writes the `Authorization` header or the query entry
/// and reads it back; a hand-written header it cannot read is "Custom". No config key of its own.
struct HTTPAuthPanel: View {
    let action: Action
    let document: EditorDocument
    let environment: InspectorFormEnvironment

    private var config: [String: JSONValue] {
        document.action(id: action.id)?.config ?? [:]
    }

    static let noneValue = ""
    /// The helper writes `Basic {{ credentials.<name> }}` verbatim, so the user must store the encoded pair (D-138).
    static let basicNote = "The credential holds the base64 of user:password; Sereno sends it as-is."

    var body: some View {
        let state = HTTPAuth.state(in: config)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            LabeledRow("Credential") {
                PopupButton(
                    selection: Binding<String?>(
                        get: {
                            switch state {
                            case .custom: nil
                            case .none: Self.noneValue
                            case let .credential(name, _, _): name
                            }
                        },
                        set: { choose(name: $0 ?? Self.noneValue, in: state) }
                    ),
                    items: items(for: state),
                    placeholder: "Custom",
                    actions: [PopupAction(
                        "New credential\u{2026}",
                        systemImage: "plus",
                        perform: environment.onNewCredential
                    )],
                    accessibilityLabel: "Credential"
                )
            }
            if case let .credential(name, style, queryKey) = state {
                LabeledRow("Send as") {
                    SegmentedControl(
                        selection: Binding(
                            get: { style },
                            set: { write(.credential(name: name, style: $0, queryKey: queryKey)) }
                        ),
                        options: HTTPAuth.Style.allCases, accessibilityLabel: "Send as", density: .dense
                    ) { $0.title }
                        .fixedSize()
                }
                if style == .query {
                    LabeledRow("Parameter") {
                        FieldTextInput(
                            text: Binding(
                                get: { queryKey ?? HTTPAuth.defaultQueryKey },
                                set: { key in
                                    guard !key.isEmpty else { return }
                                    write(.credential(name: name, style: .query, queryKey: key))
                                }
                            ),
                            prompt: HTTPAuth.defaultQueryKey, accessibilityName: "Query parameter name",
                            monospaced: true
                        )
                    }
                }
            }
            Text(Self.note(for: state))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, InspectorMetrics.controlInset)
        }
    }

    private func items(for state: HTTPAuth.State) -> [PopupItem<String>] {
        var names = environment.credentialNames
        if let current = state.credentialName, !names.contains(current) {
            names.append(current)
        }
        return [PopupItem(Self.noneValue, title: "None")] + names.map { PopupItem($0, title: $0) }
    }

    static func note(for state: HTTPAuth.State) -> String {
        switch state {
        case .none:
            "Choose a saved credential; Sereno writes the header or query parameter for you. Its value stays in the "
                + "Keychain and is never shown."
        case .custom:
            "The Authorization header was written by hand (see Headers). Choosing a credential replaces it."
        case let .credential(_, style, _):
            switch style {
            case .query:
                "Sent as a query parameter (see Params). The value stays in the Keychain and is never shown."
            case .basic:
                Self.basicNote
            case .bearer:
                "Sent as the Authorization header (see Headers). The value stays in the Keychain and is never shown."
            }
        }
    }

    private func choose(name: String, in state: HTTPAuth.State) {
        if name == Self.noneValue {
            write(.none)
        } else {
            var queryKey: String?
            if case let .credential(_, _, key) = state {
                queryKey = key
            }
            write(.credential(name: name, style: state.style ?? .bearer, queryKey: queryKey))
        }
    }

    private func write(_ new: HTTPAuth.State) {
        document.endCoalescing()
        document.setConfig(action.id, field: "auth", HTTPAuth.edits(setting: new, in: config))
        document.endCoalescing()
    }
}

#Preview("HTTP Request body") {
    let document = InspectorPreviewData.document(selecting: ["weather"])
    ControlPreviewPair {
        if let action = document.flow.actions.first(where: { $0.slug == "weather" }) {
            ActionInspector(document: document, model: nil, action: action, data: InspectorData())
                .frame(width: DesignTokens.Metrics.inspectorWidth, height: DesignTokens.Metrics.minimumWindow.height)
        }
    }
}
