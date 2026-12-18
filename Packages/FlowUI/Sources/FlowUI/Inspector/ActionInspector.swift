// ActionInspector — one selected action (DESIGN §8 layout, top to bottom): header (icon tile, type label over the
// inline-editable name, enabled switch), slug row, type description, validation banner, CONFIGURATION, SAMPLE
// EVENT, then the footer pinned under the scroll view (mockup 02 `renderInspector` / `renderFooter`).

import FlowEngine
import SwiftUI

struct ActionInspector: View {
    let document: EditorDocument
    let model: AppModel?
    let action: Action
    let data: InspectorData
    var viewState = InspectorViewState()

    @State private var controllers = TemplateControllers()
    @State private var visibleRows: Set<String> = []
    @State private var slugDraft = ""
    /// The Device Event value row's control, kept while it is edited (``DeviceEventValueStyle``).
    @State private var valueStyle: DeviceEventValueStyle?
    @FocusState private var focus: Focus?
    @AppStorage(Self.sampleCollapsedKey) private var sampleCollapsed = false

    static let sampleCollapsedKey = "ui.inspector.sampleCollapsed"

    enum Focus: Hashable {
        case name
        case slug
    }

    private var context: TemplateContext {
        TemplateContext.make(
            flow: document.flow, action: action.slug, samples: data.samples,
            credentialNames: data.credentialNames
        )
    }

    var body: some View {
        let context = context
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ScrollViewReader { scroller in
                    ScrollView {
                        let environment = environment(context)
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                            header(environment.problems, scroller)
                            if !isHTTP {
                                InspectorTopLine(
                                    problems: environment.problems, showsJump: showsJump(environment.problems),
                                    onJump: { jump(to: environment.problems.firstFieldKey, scroller) },
                                    onShowOnCanvas: showOnCanvas
                                )
                            }
                            InspectorHairline()
                            configuration(environment, scroller)
                            if action.type == .webhook {
                                // D-180: the test listener, after the form and before SAMPLE EVENT.
                                InspectorHairline()
                                WebhookListenSection(document: document, model: model, action: action)
                            }
                            InspectorHairline()
                            if let chosen = data.testSample {
                                WebhookSampleNote(sample: chosen, hasRun: data.run != nil) {
                                    document.webhookListen.useLastRun()
                                }
                            }
                            sample(context)
                        }
                        .padding(DesignTokens.Spacing.sp4)
                        // D-54: the form is exactly the pane's width; anything wider is cut, never shifts it.
                        .frame(width: proxy.size.width, alignment: .leading)
                        .clipped()
                    }
                }
                Rectangle().fill(DesignTokens.Colors.border).frame(height: DesignTokens.Metrics.hairline)
                InspectorFooter(
                    document: document, model: model, action: action, lastRun: data.run,
                    maxHeight: proxy.size.height * InspectorMetrics.footerMaxFraction
                )
                .frame(width: proxy.size.width, alignment: .leading)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
        }
        .onAppear { slugDraft = action.slug.rawValue }
        .onDisappear {
            if focus == .slug {
                commitSlug()
            }
        }
        .onChange(of: action.slug) { _, slug in
            if focus != .slug {
                slugDraft = slug.rawValue
            }
        }
        .onChange(of: focus) { old, new in
            if old == .slug, new != .slug {
                commitSlug()
            }
        }
        .onChange(of: document.inspectorFocusRequest) { focus = .name }
        .onKeyPress(.escape) {
            guard model?.isEditingText ?? (focus != nil) else { return .ignored }
            if focus == .slug {
                slugDraft = action.slug.rawValue
            }
            focus = nil
            endInspectorEditing()
            return .handled
        }
    }

    // MARK: - Header

    private var isHTTP: Bool {
        action.type == .httpRequest
    }

    /// D-137: icon tile, the name, under it "<Type> · <slug> auto|edited" (the slug editable in place), the switch;
    /// for HTTP Request the problems pill sits before the switch (D-138).
    private func header(_ problems: InspectorProblems, _ scroller: ScrollViewProxy) -> some View {
        let note = SlugEditing.note(for: slugCheck, text: slugDraft, in: document.flow, renaming: action.slug)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
                ActionIconTile(type: action.type)
                VStack(alignment: .leading, spacing: 0) {
                    TextField(
                        "Action name",
                        text: Binding(get: { action.name }, set: { document.setName(action.id, to: $0) })
                    )
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Typography.panelTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .focused($focus, equals: .name)
                    .onSubmit { focus = nil }
                    .accessibilityLabel("Action name")
                    secondaryLine(isError: note?.isError == true)
                }
                Spacer(minLength: 0)
                if isHTTP {
                    ProblemsPill(
                        problems: problems, onJump: { jump(to: $0, scroller) }, onShowOnCanvas: showOnCanvas
                    )
                }
                AccentSwitch(
                    "Action enabled",
                    isOn: Binding(get: { action.enabled }, set: { document.setActionEnabled(action.id, $0) })
                )
                .help(action.enabled ? "Disable this action" : "Enable this action")
                if let model {
                    // D-174: the action type's Docs page; Back returns here.
                    IconButton(systemImage: "questionmark.circle", label: Self.learnLabel(action.type)) {
                        model.showDocs(.action(action.type))
                    }
                }
            }
            if let note {
                Text(note.text)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(note.isError ? DesignTokens.Colors.warning : DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The Learn more button's tooltip and spoken label (D-174): "Learn about Delay".
    static func learnLabel(_ type: ActionType) -> String {
        "Learn about \(type.label)"
    }

    private var slugCheck: SlugCheck {
        SlugEditing.check(slugDraft, for: action, in: document.flow)
    }

    private func secondaryLine(isError: Bool) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Text("\(action.type.label) \u{00B7}")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize()
            TextField("slug", text: $slugDraft)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                .foregroundStyle(isError ? DesignTokens.Colors.warning : DesignTokens.Colors.textSecondary)
                .fixedSize()
                .focused($focus, equals: .slug)
                .onSubmit { focus = nil }
                .accessibilityLabel("Action slug")
            Text(SlugEditing.followsName(action) ? "auto" : "edited")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .help(SlugEditing.followsName(action) ? "Follows the name until you edit the slug"
                    : "Edited by hand; it no longer follows the name")
            Spacer(minLength: 0)
        }
    }

    private func commitSlug() {
        let check = slugCheck
        guard let target = check.renameTarget else {
            slugDraft = action.slug.rawValue
            return
        }
        let count = SlugEditing.referenceCount(to: action.slug, in: document.flow)
        if document.renameSlug(action.id, to: target) {
            slugDraft = target.rawValue
            model?.message = SlugEditing.renamedMessage(target, references: count)
        } else {
            slugDraft = action.slug.rawValue
        }
    }

    // MARK: - Banner

    private func showsJump(_ problems: InspectorProblems) -> Bool {
        guard let key = problems.firstFieldKey, let field = ActionSchemas.field(key, of: action) else { return false }
        return !visibleRows.contains(field.id)
    }

    private func showOnCanvas() {
        document.select(andCenter: action.slug)
    }

    /// Scrolls to the row writing `key` (switching the HTTP tab first) and focuses its template editor.
    private func jump(to key: String?, _ scroller: ScrollViewProxy) {
        guard let key else { return }
        if isHTTP, case let .tab(tab)? = HTTPRequestLayout.placement(ofKey: key) {
            viewState.setTab(tab, for: action.id)
        }
        let target = ActionSchemas.field(key, of: action)?.id
        Task { @MainActor in
            await Task.yield()
            if let target {
                withAnimation(.easeOut(duration: DesignTokens.Motion.base)) {
                    scroller.scrollTo(target, anchor: .center)
                }
            }
            controllers.first(forKey: key)?.focus()
        }
    }

    private func environment(_ context: TemplateContext) -> InspectorFormEnvironment {
        let style = DeviceEventValueStyle.current(remembered: valueStyle, action: action.id, config: action.config)
        return InspectorFormEnvironment(
            context: context,
            devices: data.devices,
            credentialNames: data.credentialNames,
            // Send to Flow reaches the Flows of this Flow's home only (ADR 0041 §3).
            flows: (model?.sameHomeFlows(as: document.flow) ?? [])
                .map { FlowChoice(id: $0.id.description, name: $0.name, slug: $0.slug.rawValue) },
            problems: InspectorProblems(
                issues: document.issues, action: action.slug, type: action.type, config: action.config
            ),
            controllers: controllers,
            onNewCredential: { model?.selectedSection = .credentials },
            copyText: { CopyJSON.copyToPasteboard($0) },
            deviceFeed: data.feed,
            nowFeed: data.nowFeed,
            lastKnownDeviceNames: data.knownNames,
            homeLoaded: data.isHomeLoaded,
            deviceValueAsText: style.asText,
            viewState: viewState,
            keyValueStyle: isHTTP ? .grid : .compact
        )
    }

    @ViewBuilder
    private func configuration(_ environment: InspectorFormEnvironment, _ scroller: ScrollViewProxy) -> some View {
        let style = DeviceEventValueStyle.current(remembered: valueStyle, action: action.id, config: action.config)
        Group {
            if action.type == .approval {
                ApprovalInspectorForm(
                    action: action, document: document, model: model, environment: environment
                ) { id, visible in
                    if visible {
                        visibleRows.insert(id)
                    } else {
                        visibleRows.remove(id)
                    }
                }
            } else if action.type == .runCommand {
                RunCommandInspectorForm(
                    action: action, document: document, model: model, environment: environment
                ) { id, visible in
                    if visible {
                        visibleRows.insert(id)
                    } else {
                        visibleRows.remove(id)
                    }
                }
            } else if isHTTP {
                HTTPRequestBody(
                    action: action, document: document, environment: environment,
                    tab: Binding(get: { viewState.tab(for: action.id) }, set: { viewState.setTab($0, for: action.id) })
                )
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                    ForEach(ActionSchemas.visibleFields(for: action, valueAsText: style.asText)) { field in
                        InspectorFieldRow(
                            field: field, actionID: action.id, document: document, environment: environment
                        )
                        .id(field.id)
                        .onScrollVisibilityChange(threshold: 0.5) { visible in
                            if visible {
                                visibleRows.insert(field.id)
                            } else {
                                visibleRows.remove(field.id)
                            }
                        }
                        if field.id == "secret", WebhookSecretModel.offersCopy(for: action) {
                            // ADR 0047: a generated secret is copied (Touch ID) or rotated, never shown.
                            WebhookSecretRow(document: document, model: model, action: action)
                        }
                    }
                    if let note = ActionSchemas.formNote(for: action) {
                        Text(note)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, InspectorMetrics.controlInset)
                            .accessibilityLabel(note)
                    }
                }
            }
        }
        .onChange(of: style, initial: true) { _, new in valueStyle = new }
    }

    private func sample(_ context: TemplateContext) -> some View {
        SampleEventTree(
            value: InspectorSamples.sampleEvent(of: context),
            isExpanded: Binding(get: { !sampleCollapsed }, set: { sampleCollapsed = !$0 }),
            onInsertPath: { reference in
                model?.message = insertSampleReference(reference) { CopyJSON.copyToPasteboard($0) }
            },
            copyHandler: { CopyJSON.copyToPasteboard($0) },
            onToast: { model?.message = $0 }
        )
    }
}

/// The hairline between the inspector's groups, in place of the capital section headings (D-137).
struct InspectorHairline: View {
    var body: some View {
        DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
            .accessibilityHidden(true)
    }
}
