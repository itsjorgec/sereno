// SidebarView — the source list (DESIGN §10, #13; D-30, D-34, D-35): navigation rows, the always-present Flows
// list (search, sort, "+", status dots, relative times, tag chips, inline rename, context menu per DESIGN §6),
// the pinned Settings row and the HomeKit health pill.

import FlowEngine
import SwiftUI

struct SidebarView: View {
    @Bindable var model: AppModel
    /// Which sidebar field has focus. Plain state, not `@FocusState`: both fields are `EscapeAwareTextField`s
    /// (one ⎋ must reach them on Catalyst) and mirror first-responder status through a `Binding<Bool>`.
    @State private var focus: Focus?
    @State private var pendingDelete: Flow?
    /// The pending Flow's waiting runs: the confirm gains "Its 2 open questions are withdrawn." (D-145).
    @State private var pendingDeleteWaiting = 0

    enum Focus: Hashable {
        case search
        case rename(FlowID)
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.showsHomePicker {
                // D-157: above the section rows; absent with one home, so the sidebar looks as before.
                HomePicker(model: model)
                    .padding([.horizontal, .top], DesignTokens.Spacing.sp2)
            }
            navigation
            flowsHeader
            if model.showsHomeNotice {
                HomeNoticeBanner(model: model)
            }
            flowList
            footer
        }
        .background(DesignTokens.Colors.surfaceSunken)
        .background(searchShortcut)
        .onChange(of: focus) { _, newValue in
            model.isEditingText = newValue != nil
            if newValue != nil {
                model.sidebarActive = true
            }
        }
        .onChange(of: model.renamingFlowID) { _, id in
            focus = id.map(Focus.rename)
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.name ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: {
                if !$0 {
                    pendingDelete = nil
                }
            }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let flow = pendingDelete {
                    Task { await model.deleteFlow(flow.id) }
                }
                pendingDelete = nil
            }
        } message: {
            Text(Self.deleteMessage(waiting: pendingDeleteWaiting))
        }
        .task(id: pendingDelete?.id) {
            pendingDeleteWaiting = 0
            if let id = pendingDelete?.id {
                pendingDeleteWaiting = await model.waitingRunCount(for: id)
            }
        }
        .blocksNavigation(while: pendingDelete != nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    /// The Delete Flow confirm's message, with the D-145 line when runs of the Flow wait at an Approval.
    static func deleteMessage(waiting: Int) -> String {
        let base = "Its versions and run history are deleted too. This cannot be undone."
        return WaitingRunsText.deleteLine(waiting).map { base + " " + $0 } ?? base
    }

    // MARK: Navigation (D-30, D-35)

    private var navigation: some View {
        VStack(spacing: 0) {
            ForEach(AppSection.allCases.filter { $0 != .settings }, id: \.self) { section in
                SidebarNavRow(
                    symbol: section.symbol, title: section.label, selected: model.selectedSection == section
                ) {
                    // A second click on Dashboards returns to its list page (D-72).
                    if section == .dashboards, model.selectedSection == .dashboards {
                        model.showDashboardList()
                    }
                    if section == .docs {
                        model.showDocs()
                    }
                    model.selectedSection = section
                    model.sidebarActive = true
                }
            }
            SidebarNavRow(symbol: "clock.arrow.circlepath", title: "Runs", selected: false) {
                model.openRunsDrawer()
            }
        }
        .padding([.horizontal, .top], DesignTokens.Spacing.sp2)
    }

    // MARK: Flows list

    private var flowsHeader: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Image(systemName: "magnifyingglass")
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityHidden(true)
                    EscapeAwareTextField(
                        placeholder: "Search Flows",
                        text: $model.searchText,
                        fontSize: DesignTokens.Typography.fsSM,
                        focused: Binding(
                            get: { focus == .search },
                            set: { isFocused in
                                if isFocused {
                                    focus = .search
                                } else if focus == .search {
                                    focus = nil
                                }
                            }
                        ),
                        onEscape: escapeSearch
                    )
                }
                .padding(.horizontal, DesignTokens.Spacing.sp2)
                .frame(height: DesignTokens.Spacing.sp6)
                .background(
                    DesignTokens.Colors.surface,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
                )
                sortMenu
                Button {
                    Task { await model.createFlow() }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(IconButtonStyle(density: .dense))
                .help("Add Flow (⌘N)")
                .accessibilityLabel("Add Flow")
            }
            if let tag = model.tagFilter {
                Button {
                    model.tagFilter = nil
                } label: {
                    HStack(spacing: DesignTokens.Spacing.sp1) {
                        Chip(tag, style: .accent)
                        Image(systemName: "xmark.circle.fill")
                            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear tag filter \(tag)")
            }
        }
        .padding(DesignTokens.Spacing.sp2)
    }

    /// ⎋ in the search field: clears the query, or leaves the field when it is already empty (DESIGN §7).
    private func escapeSearch() {
        switch SearchFieldEscape.action(for: model.searchText) {
        case .clear: model.searchText = ""
        case .leave: focus = nil
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $model.sort) {
                ForEach(FlowSort.allCases, id: \.self) { sort in
                    Text(sort.label).tag(sort)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Spacing.sp6, height: DesignTokens.Spacing.sp6)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sort Flows")
        .accessibilityLabel("Sort Flows by \(model.sort.label)")
    }

    private var flowList: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ScrollView {
                LazyVStack(spacing: DesignTokens.Metrics.hairline) {
                    let flows = model.visibleFlows
                    ForEach(flows) { flow in
                        row(flow, now: context.date)
                    }
                    if flows.isEmpty {
                        Text(model.searchText.isEmpty && model.tagFilter == nil
                            ? HomePickerText.emptyFlows(home: model.homeScope.flatMap(model.homeName))
                            : "No Flows match.")
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(DesignTokens.Spacing.sp3)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.sp1)
                .padding(.bottom, DesignTokens.Spacing.sp2)
            }
        }
        .frame(maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in model.importDropped(urls) }
    }

    private func row(_ flow: Flow, now: Date) -> some View {
        FlowRow(
            flow: flow,
            summary: model.runSummaries[flow.id],
            selected: flow.id == model.openFlowID && model.selectedSection == .flows,
            sidebarActive: model.sidebarActive,
            now: now,
            renaming: model.renamingFlowID == flow.id,
            homeMissing: model.showsHomePicker && model.isHomeMissing(flow),
            focus: $focus,
            onCommitRename: { name in Task { await model.renameFlow(flow.id, to: name) } },
            onCancelRename: { model.renamingFlowID = nil },
            onTag: { model.tagFilter = $0 }
        )
        .onTapGesture(count: 2) { model.renamingFlowID = flow.id }
        .simultaneousGesture(TapGesture().onEnded {
            model.open(flow.id)
            model.selectedSection = .flows
            model.sidebarActive = true
        })
        .contextMenu { contextMenu(flow) }
    }

    /// DESIGN §6 "Sidebar Flow": Run · Enable/Disable — Duplicate · Duplicate to Home… · Export… — Rename · Delete.
    @ViewBuilder
    private func contextMenu(_ flow: Flow) -> some View {
        Section {
            Button("Run") { model.runFlow(flow.id, from: nil) }
            Button(flow.enabled ? "Disable" : "Enable") {
                Task { await model.setEnabled(!flow.enabled, for: flow.id) }
            }
        }
        Section {
            Button("Duplicate") { Task { await model.duplicateFlow(flow.id) } }
            // D-159: hidden with one home.
            if model.canDuplicateToHome(flow.id) {
                Button("Duplicate to Home…") { model.requestDuplicateToHome(flow.id) }
            }
            Button("Export…") { Task { await model.requestExport(flow.id) } }
        }
        Section {
            Button("Rename") { model.renamingFlowID = flow.id }
            Button("Delete", role: .destructive) { pendingDelete = flow }
        }
    }

    /// ⌘F searches the Flows list while the sidebar has focus (DESIGN §10; elsewhere ⌘F is the palette, D-05).
    private var searchShortcut: some View {
        Button("Search Flows") { focus = .search }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!model.sidebarActive)
            .opacity(0)
            .accessibilityHidden(true)
    }

    // MARK: Footer (D-34)

    private var footer: some View {
        VStack(spacing: DesignTokens.Spacing.sp1) {
            SidebarNavRow(
                symbol: AppSection.settings.symbol,
                title: "Settings",
                selected: model.selectedSection == .settings
            ) {
                model.showSettings()
            }
            HealthPillView(pill: model.healthSummary) {
                model.showSettings(pane: "homekit")
            }
        }
        .padding(DesignTokens.Spacing.sp2)
        .overlay(alignment: .top) { ShellHairline() }
    }
}

/// A source-list navigation row (mockup 04 `.nav-item`).
struct SidebarNavRow: View {
    let symbol: String
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: symbol)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD))
                    .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary)
                    .frame(width: DesignTokens.Spacing.sp5)
                    .accessibilityHidden(true)
                Text(title)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .background(background, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var background: Color {
        if selected {
            return DesignTokens.Colors.accentSoft(for: colorScheme)
        }
        return hovering ? DesignTokens.Colors.surfaceHover : .clear
    }
}

/// The HomeKit health pill (DESIGN §10, #31 side).
struct HealthPillView: View {
    let pill: HomeKitHealthSummary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Circle()
                    .fill(color)
                    .frame(width: DesignTokens.Metrics.dotSize, height: DesignTokens.Metrics.dotSize)
                Text(pill.label)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                    .foregroundStyle(color)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(height: DesignTokens.Spacing.sp6 + DesignTokens.Metrics.hairline * 2)
            .background(DesignTokens.Colors.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Open Settings › HomeKit")
        .accessibilityLabel("HomeKit: \(pill.label)")
    }

    private var color: Color {
        switch pill.tone {
        case .good: DesignTokens.Colors.success
        case .pending: DesignTokens.Colors.warning
        case .bad: DesignTokens.Colors.danger
        }
    }
}

#Preview("Sidebar") {
    let model = ShellPreview.model()
    SidebarView(model: model)
        .frame(width: PaneLayout.sidebarDefault, height: DesignTokens.Metrics.minimumWindow.height)
        .task { model.start() }
}

#Preview("Health pills") {
    VStack {
        HealthPillView(pill: HomeKitHealthSummary(tone: .good, label: "Connected · 14 devices")) {}
        HealthPillView(pill: HomeKitHealthSummary(tone: .pending, label: "Reconnecting…")) {}
        HealthPillView(pill: HomeKitHealthSummary(tone: .bad, label: "Not authorized")) {}
    }
    .padding(DesignTokens.Spacing.sp4)
    .frame(width: PaneLayout.sidebarDefault)
}
