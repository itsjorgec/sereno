// ShellToolbar — the window toolbar (DESIGN §12 #12, mockup 01 `.toolbar`): Back / Forward (D-101), Flows popover (only
// while the sidebar is
// collapsed, D-77), inline-editable Flow name, enabled switch, Run ▶ / Test / Share, zoom percentage menu, theme menu,
// pane toggles (D-49, D-58; the drawer toggle only in Flows, D-76).
// 44 pt tall.

import FlowEngine
import SwiftUI

struct ShellToolbar: View {
    @Bindable var model: AppModel
    @State private var showsFlows = false
    @State private var nameDraft = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            paneToggle(.sidebar)
            navigationArrows
            // D-77: the chooser repeats the sidebar's Flows list, so it shows only while the sidebar is collapsed.
            if model.showsFlowChooser {
                flowsButton
                separator
            }
            if let document = model.document, model.selectedSection == .flows {
                nameField(document)
                saveStateLabel(document.saveState)
                AccentSwitch("Flow enabled", isOn: enabledBinding(document))
                    .help(document.flow.enabled ? "Disable this Flow" : "Enable this Flow")
            } else {
                Text(model.selectedSection.label)
                    .font(DesignTokens.Typography.flowTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            Spacer(minLength: DesignTokens.Spacing.sp2)
            if let document = model.document, model.selectedSection == .flows {
                actionButtons(document)
                separator
                zoomMenu(document)
            }
            themeMenu
            // D-76: the drawer toggle exists only in Flows (hidden, not disabled, elsewhere).
            if model.drawerAvailable {
                paneToggle(.drawer)
            }
            paneToggle(.inspector)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: DesignTokens.Metrics.toolbarHeight)
        .background(DesignTokens.Colors.surface)
        .overlay(alignment: .bottom) { ShellHairline() }
        .onChange(of: nameFocused) { _, focused in
            model.isEditingText = focused
            if !focused {
                model.document?.endCoalescing()
            }
        }
    }

    /// The three panes the toolbar toggles (D-49, D-58); ⌘1 / ⌘2 / ⌘3 and the View menu do the same. The sidebar
    /// toggle sits at the far left; the drawer and inspector toggles at the far right, in that order (Xcode's
    /// navigator | debug area | inspector).
    enum Pane: CaseIterable {
        case sidebar, drawer, inspector

        var symbol: String {
            switch self {
            case .sidebar: "sidebar.leading"
            case .drawer: "rectangle.bottomthird.inset.filled"
            case .inspector: "sidebar.trailing"
            }
        }

        var name: String {
            switch self {
            case .sidebar: "Sidebar"
            case .drawer: "Runs & Events"
            case .inspector: "Inspector"
            }
        }

        /// The menu command's shortcut glyphs, so the tooltip cannot drift from the key binding.
        var shortcut: String {
            command.shortcut?.display ?? ""
        }

        /// The menu command whose shortcut and action this toggle mirrors (one source of truth with ⌘1/⌘2/⌘3).
        var command: MenuCommand {
            switch self {
            case .sidebar: .toggleSidebar
            case .drawer: .toggleDrawer
            case .inspector: .toggleInspector
            }
        }

        /// Whether the pane is hidden in `layout`; the drawer is stored as open, the side panes as collapsed.
        func isCollapsed(in layout: PaneLayout) -> Bool {
            switch self {
            case .sidebar: layout.sidebarCollapsed
            case .drawer: !layout.drawerOpen
            case .inspector: layout.inspectorCollapsed
            }
        }

        /// Toggles the pane through the same `AppModel` call its menu command makes.
        @MainActor
        func toggle(_ model: AppModel) {
            switch self {
            case .sidebar: model.toggleSidebar()
            case .drawer: model.toggleDrawer()
            case .inspector: model.toggleInspector()
            }
        }

        /// "Hide Sidebar (⌘1)" while the pane shows, "Show Sidebar (⌘1)" while it is collapsed.
        func tooltip(collapsed: Bool) -> String {
            "\(collapsed ? "Show" : "Hide") \(name) (\(shortcut))"
        }
    }

    private func paneToggle(_ pane: Pane) -> some View {
        let tooltip = pane.tooltip(collapsed: pane.isCollapsed(in: model.layout))
        return Button {
            pane.toggle(model)
        } label: {
            Image(systemName: pane.symbol)
        }
        .buttonStyle(IconButtonStyle())
        .accessibilityLabel(tooltip)
        .help(tooltip)
    }

    // MARK: Back / Forward (D-101)

    private var navigationArrows: some View {
        HStack(spacing: DesignTokens.Metrics.NavigationArrows.spacing) {
            navigationArrow(.back, symbol: "chevron.backward", command: .back, enabled: model.backPlace != nil)
            navigationArrow(.forward, symbol: "chevron.forward", command: .forward, enabled: model.forwardPlace != nil)
        }
    }

    /// One arrow: off with nowhere to go; the tooltip names the destination and the key ("Back to Den Lights (⌘[)"),
    /// the spoken label the destination.
    private func navigationArrow(
        _ direction: NavigationDirection, symbol: String, command: MenuCommand, enabled: Bool
    ) -> some View {
        let label = model.navigationLabel(direction)
        let key = command.shortcut?.display ?? ""
        return Button {
            model.navigate(direction)
        } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(IconButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
        .help("\(label) (\(key))")
    }

    private var separator: some View {
        ShellHairline(axis: .vertical)
            .frame(height: DesignTokens.Spacing.sp5)
    }

    // MARK: Flows popover

    private var flowsButton: some View {
        Button {
            showsFlows.toggle()
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text("Flows")
                Image(systemName: "chevron.down")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
            }
        }
        .buttonStyle(TextButtonStyle(density: .regular))
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .accessibilityLabel("Choose Flow")
        .popover(isPresented: $showsFlows, arrowEdge: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.visibleFlows) { flow in
                        Button {
                            model.open(flow.id)
                            showsFlows = false
                        } label: {
                            HStack(spacing: DesignTokens.Spacing.sp2) {
                                FlowStatusDot(dot: model.runSummaries[flow.id]?.dot ?? .never)
                                Text(flow.name)
                                    .font(DesignTokens.Typography.body)
                                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                                    .opacity(flow.enabled ? 1 : 0.5)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, DesignTokens.Spacing.sp3)
                            .frame(height: DesignTokens.Metrics.rowHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if model.flows.isEmpty {
                        Text("No Flows yet.")
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(DesignTokens.Spacing.sp3)
                    }
                }
                .padding(.vertical, DesignTokens.Spacing.sp1)
            }
            .frame(width: PaneLayout.sidebarDefault, height: DesignTokens.Metrics.rowHeight * 12)
            .background(DesignTokens.Colors.surfaceRaised)
        }
    }

    // MARK: Name, save state, enabled

    private func nameField(_ document: EditorDocument) -> some View {
        TextField("Flow name", text: $nameDraft)
            .textFieldStyle(.plain)
            .font(DesignTokens.Typography.flowTitle)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .fixedSize()
            .focused($nameFocused)
            .onAppear { nameDraft = document.flow.name }
            .onChange(of: document.flow.name) { _, name in
                if !nameFocused {
                    nameDraft = name
                }
            }
            .onChange(of: document.flow.id) { nameDraft = document.flow.name }
            .onChange(of: nameDraft) { _, draft in
                if nameFocused, draft != document.flow.name {
                    document.setFlowName(draft)
                }
            }
            .onSubmit { nameFocused = false }
            .accessibilityLabel("Flow name")
    }

    @ViewBuilder
    private func saveStateLabel(_ state: SaveState) -> some View {
        let text: String? = switch state {
        case .saved: nil
        case .dirty: "Edited"
        case .saving: "Saving…"
        case .failed: "Not saved"
        }
        if let text {
            Text(text)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(state == .dirty || state == .saving
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.danger)
        }
    }

    private func enabledBinding(_ document: EditorDocument) -> Binding<Bool> {
        Binding(
            get: { document.flow.enabled },
            set: { enabled in Task { await model.setEnabled(enabled, for: document.flow.id) } }
        )
    }

    // MARK: Run / Test / Share

    private func actionButtons(_ document: EditorDocument) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Button {
                document.runFlow(from: nil)
            } label: {
                Label("Run", systemImage: "play.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .help("Run Flow now (⌘R)")
            Button("Test") {
                if let slug = document.selection.first, document.selection.count == 1 {
                    document.testAction(slug)
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(document.selection.count != 1)
            .help("Test the selected action (⌘⇧R)")
            Button("Share") {
                Task { await model.requestExport(document.flow.id) }
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("Export as .flow.json (⌘⇧E)")
        }
    }

    // MARK: Zoom and theme

    private func zoomMenu(_ document: EditorDocument) -> some View {
        Menu {
            Button("Fit to Screen") { document.requestZoom(.fit) }
            Button("100%") { document.requestZoom(.actualSize) }
            Button("50%") { document.requestZoom(.scale(0.5)) }
            Button("200%") { document.requestZoom(.scale(2)) }
            Divider()
            Button("Zoom In") { document.requestZoom(.zoomIn) }
            Button("Zoom Out") { document.requestZoom(.zoomOut) }
        } label: {
            Text("\(Int((document.viewport.scale * 100).rounded()))%")
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(minWidth: DesignTokens.Spacing.sp8, minHeight: DesignTokens.Metrics.rowHeight)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Zoom level")
    }

    private var themeMenu: some View {
        Menu {
            Picker("Appearance", selection: $model.theme) {
                Text("System").tag(ThemePreference.system)
                Text("Light").tag(ThemePreference.light)
                Text("Dark").tag(ThemePreference.dark)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "circle.lefthalf.filled")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Metrics.rowHeight, height: DesignTokens.Metrics.rowHeight)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Appearance")
    }
}

#Preview("Toolbar") {
    let model = ShellPreview.model()
    ShellToolbar(model: model)
        .frame(width: DesignTokens.Metrics.minimumWindow.width)
        .task { model.start() }
}
