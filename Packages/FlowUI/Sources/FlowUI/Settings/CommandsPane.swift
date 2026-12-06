// CommandsPane — Settings › Commands (D-163, D-164; ADR 0042 §7, §10): the intro, the Scripts folder group (path,
// Open Scripts Folder, Copy Path; the bridge-missing line), the numbered empty state with the copyable Terminal
// block, one 28 pt row per script (status dot, name, slug, status word, one trailing button, ⋯ menu), the selected
// row's detail with the last Test run, and the collapsed "Other files" group. The pane rescans on appear, on
// `commandsChanged` and when the app becomes active; there is no Refresh button. Sheets: approve / review changes
// (D-165) and the Test run parameters (D-164).

import FlowEngine
import FlowServices
import SwiftUI

extension DesignTokens.Metrics {
    /// The Approve sheet: wide enough for an 80-column script in the monospace face (D-165).
    static let commandSheetWidth: CGFloat = 600
    /// The approval sheet's file view is at most 320 pt tall (D-165).
    static let commandFileMaxHeight: CGFloat = 320
    /// The diff above it in "Review changes…".
    static let commandDiffMaxHeight: CGFloat = 200
    /// The Test run output preview in the detail group.
    static let commandOutputMaxHeight: CGFloat = 220
}

struct CommandsPane: View {
    let app: AppModel
    @State private var model: CommandsModel
    @Environment(\.scenePhase) private var scenePhase

    init(app: AppModel) {
        self.app = app
        _model = State(initialValue: CommandsModel.live(app: app))
    }

    var body: some View {
        CommandsContent(model: model)
            .task { await model.start(events: app.runtime.events()) }
            // D-163: the folder is read again when the app becomes active (a script added in Terminal shows up).
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await model.refresh() }
                }
            }
            .onDisappear { model.stop() }
    }
}

/// The pane over a model alone, so previews and hosted tests need no runtime.
struct CommandsContent: View {
    @Bindable var model: CommandsModel

    var body: some View {
        Group {
            if model.showingGuide {
                CommandsGuideView(folder: model.snapshot?.folder?.path, onBack: { model.showingGuide = false })
            } else {
                content
            }
        }
        .sheet(item: $model.review) { review in
            CommandApprovalSheet(
                review: review,
                working: model.approving,
                onCancel: { model.cancelApproval() },
                onApprove: { Task { await model.confirmApproval() } }
            )
            .presentationSizing(.fitted)
        }
        .sheet(item: $model.testRequest) { _ in
            CommandTestRunSheet(
                request: $model.testRequest,
                onCancel: { model.cancelTestRun() },
                onRun: { Task { await model.confirmTestRun() } }
            )
            .presentationSizing(.fitted)
        }
        .blocksNavigation(while: model.review != nil || model.testRequest != nil)
    }

    private var content: some View {
        PaneScaffold(title: CommandsText.title) {
            TextButton(CommandsText.guideButton) { model.showingGuide = true }
        } content: {
            Text(CommandsText.intro)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, DesignTokens.Spacing.sp2)
            folderGroup
            if model.isAvailable, model.snapshot != nil {
                if model.isEmpty {
                    CommandsEmptyState(model: model)
                } else {
                    scriptsGroup
                    if let selected = model.selected {
                        CommandDetailView(model: model, listing: selected)
                    }
                    if !model.otherFiles.isEmpty {
                        otherFilesGroup
                    }
                }
            }
            if let error = model.errorMessage {
                SettingsNote(text: error, tone: .danger)
            }
        }
    }

    // MARK: Folder

    private var folderGroup: some View {
        SettingsGroup(title: "Scripts folder") {
            if !model.isAvailable {
                Text(CommandsText.bridgeMissing)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let path = model.folderPath {
                LabeledRow("Folder") {
                    Text(path)
                        .font(DesignTokens.Typography.template)
                        .foregroundStyle(model.folderExists
                            ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LabeledRow("") {
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        CommandsOpenFolderButton(model: model)
                        CopyButton(CommandsText.copyPath) { model.copyText(model.snapshot?.folder?.path ?? path) }
                    }
                }
            }
        }
    }

    // MARK: Scripts

    private var scriptsGroup: some View {
        SettingsGroup(title: "Scripts") {
            if !model.commands.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.commands) { listing in
                        CommandRowView(model: model, listing: listing, selected: listing.slug == model.selectedSlug)
                    }
                }
                .background(
                    DesignTokens.Colors.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
                )
            }
        }
    }

    private var otherFilesGroup: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            DisclosureGroup(isExpanded: $model.otherFilesExpanded) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                    ForEach(model.otherFiles) { file in
                        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                            Text(file.name)
                                .font(DesignTokens.Typography.template)
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                            Text("— " + file.reason.message)
                                .font(DesignTokens.Typography.body)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, DesignTokens.Spacing.sp1)
            } label: {
                SectionHeader(CommandsText.otherFiles + " (\(model.otherFiles.count))")
            }
        }
        .padding(.bottom, DesignTokens.Spacing.sp4)
    }
}

/// "Open Scripts Folder": disabled with the D-163 tooltip while the folder does not exist.
private struct CommandsOpenFolderButton: View {
    let model: CommandsModel

    var body: some View {
        SecondaryButton(CommandsText.openFolder, density: .dense) { Task { await model.openFolder() } }
            .disabled(!model.folderExists)
            .help(model.folderExists ? "" : CommandsText.folderMissingTooltip)
    }
}

// MARK: - Empty state

/// D-163: "No scripts yet", four numbered steps, the Terminal block with a copy button, the closing line.
private struct CommandsEmptyState: View {
    let model: CommandsModel

    var body: some View {
        SettingsGroup(title: CommandsText.emptyHeading) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                CommandsNumberedStep(number: 1, text: CommandsText.stepOpen) {
                    CommandsOpenFolderButton(model: model)
                }
                CommandsNumberedStep(number: 2, text: CommandsText.stepCreate) {
                    if let block = model.exampleSetup {
                        CommandCodeBlock(text: block, copyLabel: "Copy") { model.copyText(block) }
                    }
                }
                CommandsNumberedStep(number: 3, text: CommandsText.stepApprove) { EmptyView() }
                CommandsNumberedStep(number: 4, text: CommandsText.stepAdd) { EmptyView() }
                Text(CommandsText.neverRuns)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A step in the D-147 anatomy without ticks: the number in a 24 pt circle, the text, then its controls.
struct CommandsNumberedStep<Controls: View>: View {
    let number: Int
    let text: String
    @ViewBuilder var controls: () -> Controls

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sp3) {
            ZStack {
                Circle().strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
                Text(String(number))
                    .font(DesignTokens.Typography.subtitle.weight(DesignTokens.Typography.weightSemibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .frame(width: DesignTokens.Metrics.guideStepNumber, height: DesignTokens.Metrics.guideStepNumber)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                Text(text)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                controls()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(number)")
    }
}

/// A monospace, selectable block with a copy button under it (D-129 `CopyButton`).
struct CommandCodeBlock: View {
    let text: String
    let copyLabel: String
    let copy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(text)
                .font(DesignTokens.Typography.template)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(DesignTokens.Spacing.sp2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    DesignTokens.Colors.surfaceSunken,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
            CopyButton(copyLabel, copy: copy)
        }
    }
}

// MARK: - Row

/// One 28 pt script row (D-164): status dot, name, slug, status word, one trailing button, ⋯ menu; the detail line
/// (chmod copy, parser message, "Still running") and the D-165 "file changed" warning under it.
private struct CommandRowView: View {
    let model: CommandsModel
    let listing: CommandListing
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                CommandStatusDot(listing: listing)
                Text(listing.displayName)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Text(listing.slug)
                    .font(DesignTokens.Typography.template)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: DesignTokens.Spacing.sp2)
                status
                trailingButton
                menu
            }
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            detail
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .background(selected ? AnyView(AccentSoftFill()) : AnyView(hovering
                ? DesignTokens.Colors.surfaceHover : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { model.selectedSlug = listing.slug }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(listing.displayName)
        .accessibilityValue(CommandsText.statusWord(listing))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var status: some View {
        let word = CommandsText.statusWord(listing)
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if case .running = listing.runState {
                ProgressView().controlSize(.mini)
            }
            Text(word)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(CommandStatusDot.color(listing))
        }
    }

    @ViewBuilder
    private var trailingButton: some View {
        if let action = CommandsText.primaryAction(listing.status) {
            let blocked = action != .testRun && !model.canApprove
            SecondaryButton(action.title, density: .dense) {
                Task { await model.perform(action, on: listing.slug) }
            }
            .disabled(blocked || (action == .testRun && (listing.runState.isBusy || model.isTesting(listing.slug))))
            .help(blocked ? CommandsText.cannotAuthenticate : "")
        }
    }

    private var menu: some View {
        Menu {
            Button("Reveal in Finder") { Task { await model.reveal(listing.slug) } }
            Button("Copy name") { model.copyText(listing.slug) }
            if listing.status == .ready || listing.status == .changedSinceApproval {
                Divider()
                Button("Revoke approval") { Task { await model.revoke(listing.slug) } }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More for \(listing.displayName)")
    }

    @ViewBuilder
    private var detail: some View {
        if let line = CommandsText.statusDetail(listing, now: model.now()) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                Text(line)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(CommandStatusDot.color(listing))
                    .fixedSize(horizontal: false, vertical: true)
                if listing.status == .notExecutable, listing.runState == .idle,
                   let command = model.chmodCommand(listing)
                {
                    CopyButton("Copy") { model.copyText(command) }
                        .accessibilityLabel("Copy the chmod command")
                }
            }
            .padding(.bottom, DesignTokens.Spacing.sp1)
        }
        if let warning = model.rowWarnings[listing.slug] {
            Text(warning)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.warning)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, DesignTokens.Spacing.sp1)
        }
    }
}

/// The row's dot, in the status colour (D-164: `success`, `warning`, `danger`; `accent` while running).
private struct CommandStatusDot: View {
    let listing: CommandListing

    static func color(_ listing: CommandListing) -> Color {
        switch listing.runState {
        case .running: return DesignTokens.Colors.accent
        case .abandoned: return DesignTokens.Colors.warning
        case .idle: break
        }
        switch listing.status {
        case .ready: return DesignTokens.Colors.success
        case .needsApproval, .changedSinceApproval, .notExecutable, .missing: return DesignTokens.Colors.warning
        case .invalid: return DesignTokens.Colors.danger
        }
    }

    var body: some View {
        Circle()
            .fill(Self.color(listing))
            .frame(width: DesignTokens.Metrics.dotSize, height: DesignTokens.Metrics.dotSize)
            .accessibilityHidden(true)
    }
}

// MARK: - Detail

/// The selected row's group (D-164): description, file, parameters, output, timeout, approval, Flows that use it,
/// lint warnings, and the last Test run.
private struct CommandDetailView: View {
    let model: CommandsModel
    let listing: CommandListing

    var body: some View {
        SettingsGroup(title: listing.displayName) {
            if let description = listing.spec?.description {
                LabeledRow("Description") { value(description) }
            }
            LabeledRow("File") {
                Text(CommandsText.fileLine(listing.file))
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let spec = listing.spec {
                LabeledRow("Parameters") { CommandParamsTable(params: spec.params) }
                LabeledRow("Output") { value(CommandsText.output(spec.output)) }
                LabeledRow("Timeout") { value(CommandsText.timeout(spec.timeoutSeconds)) }
            }
            LabeledRow("Approval") { value(CommandsText.approval(listing.approval)) }
            LabeledRow("Used by") { usedBy }
            if !listing.lint.isEmpty {
                LabeledRow("Warnings") {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                        ForEach(listing.lint, id: \.self) { warning in
                            Text(warning.message)
                                .font(DesignTokens.Typography.body)
                                .foregroundStyle(DesignTokens.Colors.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if model.isTesting(listing.slug) {
                LabeledRow("Test run") {
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        ProgressView().controlSize(.small)
                        value("Running…")
                    }
                }
            } else if let result = model.testResults[listing.slug] {
                LabeledRow("Test run") { CommandTestResultView(result: result) }
            }
        }
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var usedBy: some View {
        let flows = model.usedBy(listing.slug)
        if flows.isEmpty {
            value(CommandsText.noFlowUsesIt)
        } else {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(flows.count == 1 ? "1 Flow:" : "\(flows.count) Flows:")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                ForEach(flows, id: \.id) { flow in
                    TextButton(flow.name) { model.openFlow(flow.id) }
                }
            }
        }
    }
}

/// The parameters as a small table: Name, Type, Required, Rules, Flag (D-164); "No parameters." when none.
private struct CommandParamsTable: View {
    let params: [CommandParam]

    var body: some View {
        if params.isEmpty {
            Text(CommandsText.noParameters)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        } else {
            Grid(
                alignment: .leading,
                horizontalSpacing: DesignTokens.Spacing.sp3,
                verticalSpacing: DesignTokens.Spacing.sp1
            ) {
                GridRow {
                    ForEach(["Name", "Type", "Required", "Rules", "Flag"], id: \.self) { header in
                        Text(header)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                ForEach(params) { param in
                    GridRow {
                        Text(param.id).font(DesignTokens.Typography.template)
                        Text(CommandsText.typeName(param.type))
                        Text(CommandsText.required(param))
                        Text(CommandsText.rules(param)).fixedSize(horizontal: false, vertical: true)
                        Text(CommandsText.flag(param)).font(DesignTokens.Typography.template)
                    }
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                }
            }
        }
    }
}

/// A Test run's result (D-164): "Exit 0 · 31.2 s", the D-167 error line on failure, the output (JSON tree or
/// monospace text) and the "Error output (3 lines)" disclosure.
struct CommandTestResultView: View {
    let result: CommandTestRunResult
    @State private var stderrShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            if let line = CommandsText.testRunLine(result) {
                Text(line)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(result.error == nil
                        ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.danger)
            }
            if let error = result.error {
                Text(error.message)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            output
            if let stderr = CommandsText.testRunStderr(result) {
                DisclosureGroup(isExpanded: $stderrShown) {
                    ScrollView {
                        Text(stderr.text)
                            .font(DesignTokens.Typography.template)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: DesignTokens.Metrics.commandOutputMaxHeight / 2)
                } label: {
                    Text(CommandsText.stderrTitle(stderr.text, truncated: stderr.truncated))
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
        }
    }

    @ViewBuilder
    private var output: some View {
        if case let .object(event)? = result.event, let value = event["output"] {
            switch value {
            case .null:
                EmptyView()
            case let .string(text):
                ScrollView {
                    Text(text)
                        .font(DesignTokens.Typography.template)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: DesignTokens.Metrics.commandOutputMaxHeight / 2)
            default:
                ScrollView {
                    JSONViewer(value: value)
                }
                .frame(height: DesignTokens.Metrics.commandOutputMaxHeight)
            }
        }
    }
}

#Preview("Commands") {
    CommandsContent(model: CommandsPreview.model())
        .frame(width: 720, height: 720)
}

#Preview("Commands, empty") {
    CommandsContent(model: CommandsPreview.model(empty: true))
        .frame(width: 720, height: 640)
}
