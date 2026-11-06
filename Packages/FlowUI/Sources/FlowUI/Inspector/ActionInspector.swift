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

    @State private var controllers = TemplateControllers()
    @State private var slugDraft = ""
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
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                            header
                            slugRow
                            Text(action.type.summaryDescription)
                                .font(DesignTokens.Typography.subtitle)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            banner(scroller)
                            configuration(context)
                            sample(context)
                        }
                        .padding(DesignTokens.Spacing.sp4)
                        // D-54: the form is exactly the pane's width; anything wider is cut, never shifts it.
                        .frame(width: proxy.size.width, alignment: .leading)
                        .clipped()
                    }
                }
                Rectangle().fill(DesignTokens.Colors.border).frame(height: 1)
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

    private var header: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
            ActionIconTile(type: action.type)
            VStack(alignment: .leading, spacing: 0) {
                Text(action.type.label)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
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
            }
            Spacer(minLength: 0)
            AccentSwitch(
                "Action enabled",
                isOn: Binding(get: { action.enabled }, set: { document.setActionEnabled(action.id, $0) })
            )
            .help(action.enabled ? "Disable this action" : "Enable this action")
        }
    }

    // MARK: - Slug (D-12)

    private var slugCheck: SlugCheck {
        SlugEditing.check(slugDraft, for: action, in: document.flow)
    }

    private var slugRow: some View {
        let note = SlugEditing.note(for: slugCheck, text: slugDraft, in: document.flow, renaming: action.slug)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text("Slug")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                TextField("slug", text: $slugDraft)
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Typography.template)
                    .foregroundStyle(note?.isError == true ? DesignTokens.Colors.warning : DesignTokens.Colors
                        .textPrimary)
                    .focused($focus, equals: .slug)
                    .onSubmit { focus = nil }
                    .accessibilityLabel("Action slug")
                if SlugEditing.followsName(action) {
                    Text("auto")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .help("Follows the name until you edit the slug")
                }
            }
            if let note {
                Text(note.text)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(note.isError ? DesignTokens.Colors.warning : DesignTokens.Colors.textSecondary)
            }
        }
    }

    /// Commits the slug draft (focus left the field or ↩): a valid new slug renames everywhere (D-12); anything
    /// else reverts.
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

    @ViewBuilder
    private func banner(_ scroller: ScrollViewProxy) -> some View {
        let banner = InspectorBanner(
            issues: document.issues,
            action: action.slug,
            type: action.type,
            config: action.config
        )
        if !banner.isEmpty {
            Button {
                jump(to: banner.jumpKey, scroller)
            } label: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                    ForEach(Array(banner.lines.enumerated()), id: \.offset) { _, line in
                        BannerLine(text: line.text, style: line.style)
                    }
                    if banner.jumpKey != nil {
                        Text("Jump to first ›")
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                .padding(DesignTokens.Spacing.sp2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(fill(for: banner.style), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
            }
            .buttonStyle(.plain)
            .disabled(banner.jumpKey == nil)
            .accessibilityLabel(banner.lines.map(\.text).joined(separator: " "))
            .accessibilityHint("Jumps to the first field with a problem")
        }
    }

    private func fill(for style: InspectorBanner.Line.Style) -> Color {
        switch style {
        case .error: DesignTokens.Colors.dangerSoft
        case .warning: DesignTokens.Colors.warningSoft
        case .muted: DesignTokens.Colors.surfaceSunken
        }
    }

    /// Scrolls the field into view and focuses it when it is a template field (DESIGN §8 "click jumps").
    private func jump(to key: String?, _ scroller: ScrollViewProxy) {
        guard let key, let field = ActionSchemas.field(key, of: action) else { return }
        withAnimation(.easeOut(duration: DesignTokens.Motion.base)) {
            scroller.scrollTo(field.id, anchor: .center)
        }
        controllers.first(forKey: key)?.focus()
    }

    // MARK: - Configuration

    private func configuration(_ context: TemplateContext) -> some View {
        let environment = InspectorFormEnvironment(
            context: context,
            devices: data.devices,
            credentialNames: data.credentialNames,
            flows: (model?.currentFlows ?? []).filter { $0.id != document.flow.id }
                .map { FlowChoice(id: $0.id.description, name: $0.name, slug: $0.slug.rawValue) },
            configIssues: ActionConfigs.issues(for: action),
            controllers: controllers,
            onNewCredential: { model?.selectedSection = .credentials },
            copyText: { text in
                CopyJSON.copyToPasteboard(text)
                model?.message = CopyJSON.toastMessage
            },
            deviceFeed: data.feed,
            lastKnownDeviceNames: data.knownNames
        )
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            SectionHeader("Configuration")
            ForEach(ActionSchemas.visibleFields(for: action)) { field in
                InspectorFieldRow(field: field, actionID: action.id, document: document, environment: environment)
                    .id(field.id)
            }
        }
        .environment(\.capabilityFieldContext, capabilityContext)
    }

    /// What the Capability field needs beyond its options (D-89, D-90): the Home, the stored devices, whether the
    /// step can set only Controls, the live feeds, and the edit that also resets a trigger's condition that no longer
    /// fits the new capability (D-92 hand-off).
    private var capabilityContext: CapabilityFieldContext {
        let writableOnly = ActionSchemas.fields(for: action.type).first { $0.kind == .capability }?
            .writableOnly ?? false
        let id = action.id
        let type = action.type
        return CapabilityFieldContext(
            devices: data.devices,
            selection: InspectorFieldCoding.deviceIDs(in: action.config),
            mode: writableOnly ? .action : .trigger,
            deviceFeed: data.feed,
            nowFeed: data.nowFeed,
            choose: { [document] capability in
                let config = document.action(id: id)?.config ?? [:]
                document.setConfig(
                    id, field: "capability", CapabilityChoice.edits(choosing: capability, in: config, type: type)
                )
            }
        )
    }

    // MARK: - Sample event (D-13)

    private func sample(_ context: TemplateContext) -> some View {
        SampleEventTree(
            value: InspectorSamples.sampleEvent(of: context),
            isExpanded: Binding(get: { !sampleCollapsed }, set: { sampleCollapsed = !$0 }),
            onInsertPath: { reference in
                model?.message = insertSampleReference(reference) { CopyJSON.copyToPasteboard($0) }
            },
            copyHandler: { CopyJSON.copyToPasteboard($0) },
            onCopyJSON: { model?.message = CopyJSON.toastMessage },
            onToast: { model?.message = $0 }
        )
    }
}
