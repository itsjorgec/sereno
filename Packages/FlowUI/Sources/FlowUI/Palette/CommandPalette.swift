// CommandPalette — the ⌘K palette (DESIGN §5 "Add" / "Find", component #9): 560 pt wide, top at 16 % of the
// window, fuzzy search grouped Actions · Flows · Devices · Commands with right-aligned shortcut hints, find mode
// for ⌘F / ⌘⇧F, ↑↓ ↩ ⎋. `ActionPaletteOverlay` is the shell's mount point (it keeps its name and init so
// `AppShellView` is unchanged) and owns the `paletteRequest` semantics.

import DeviceKit
import FlowEngine
import SwiftUI

/// The palette card over a `PaletteModel`.
struct CommandPalette: View {
    let model: PaletteModel
    let onChoose: (PaletteItem) -> Void
    let onDismiss: () -> Void

    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            searchField
            ShellHairline()
            results
        }
        .frame(width: DesignTokens.Metrics.paletteWidth)
        .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
        )
        .tokenShadow(.popover)
        .onAppear { searchFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.mode.placeholder)
    }

    private var searchField: some View {
        @Bindable var model = model
        return HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField(model.mode.placeholder, text: $model.query)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsLG))
                .focused($searchFocused)
                .onSubmit { model.highlightedItem.map(onChoose) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.escape) {
                    onDismiss()
                    return .handled
                }
        }
        .padding(DesignTokens.Spacing.sp3)
    }

    private var results: some View {
        let sections = model.sections
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections, id: \.group) { section in
                        Text(section.group.title.uppercased())
                            .font(DesignTokens.Typography.ui(
                                DesignTokens.Typography.fsXS, weight: DesignTokens.Typography.weightSemibold
                            ))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(.horizontal, DesignTokens.Spacing.sp3)
                            .padding(.top, DesignTokens.Spacing.sp2)
                        ForEach(section.items) { item in
                            row(item)
                                .id(item.id)
                        }
                    }
                    if sections.isEmpty {
                        Text(emptyMessage)
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(DesignTokens.Spacing.sp3)
                    }
                }
                .padding(.bottom, DesignTokens.Spacing.sp2)
            }
            .frame(maxHeight: DesignTokens.Metrics.rowHeight * 14)
            .onChange(of: model.highlighted) {
                if let id = model.highlightedItem?.id {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private var emptyMessage: String {
        switch model.mode {
        case .findInFlow, .findAcrossFlows: "No node matches “\(model.query)”."
        case .add: "No action matches “\(model.query)”."
        case .commands: "Nothing matches “\(model.query)”."
        }
    }

    private func row(_ item: PaletteItem) -> some View {
        let isHighlighted = model.highlightedItem == item
        return Button {
            onChoose(item)
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                marker(for: item)
                Text(item.title)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                if !item.detail.isEmpty {
                    Text(item.detail)
                        .font(item.group == .nodes ? DesignTokens.Typography.mono(DesignTokens.Typography.fsSM)
                            : DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let shortcut = item.shortcut {
                    Text(shortcut)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .background(isHighlighted ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func marker(for item: PaletteItem) -> some View {
        if let type = item.type {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                .fill(DesignTokens.Colors.category(type.category))
                .frame(width: DesignTokens.Metrics.nodeStripeWidth, height: DesignTokens.Spacing.sp5)
        } else {
            Image(systemName: symbol(for: item.group))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: DesignTokens.Metrics.nodeStripeWidth + DesignTokens.Spacing.sp2)
                .accessibilityHidden(true)
        }
    }

    private func symbol(for group: PaletteGroup) -> String {
        switch group {
        case .actions, .nodes: "square"
        case .flows: AppSection.flows.symbol
        case .devices: AppSection.devices.symbol
        case .commands: "command"
        }
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        model.move(delta)
        return .handled
    }
}

/// The palette placed per DESIGN §5 over a scrim; a click outside dismisses. Mounted by `AppShellView` while
/// `document.paletteRequest` is set.
struct ActionPaletteOverlay: View {
    let document: EditorDocument

    @State private var model = PaletteModel(mode: .commands)
    @State private var applied = false
    private let launcher = PaletteLauncher.shared

    /// The shell's model: the document's command handler is the `AppModel` that opened it.
    private var appModel: AppModel? {
        document.commands as? AppModel
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                DesignTokens.Colors.scrim
                    .ignoresSafeArea()
                    .onTapGesture { document.paletteRequest = nil }
                    .accessibilityHidden(true)
                CommandPalette(
                    model: model,
                    onChoose: { PaletteActions.perform($0.choice, document: document, model: appModel) },
                    onDismiss: { document.paletteRequest = nil }
                )
                .padding(.top, proxy.size.height * DesignTokens.Metrics.paletteTopFraction)
            }
        }
        .onAppear(perform: apply)
        .onChange(of: launcher.requestedMode) { _, requested in
            if requested != nil {
                apply()
            }
        }
        .task { await refreshContext() }
        .onChange(of: appModel?.flows) { Task { await refreshContext() } }
    }

    private func apply() {
        let request = document.paletteRequest ?? PaletteRequest()
        model.setMode(PaletteLauncher.mode(for: request, requested: launcher.consume()))
        applied = true
    }

    private func refreshContext() async {
        let devices: [Device] = if let hub = await appModel?.runtime.deviceHub {
            await hub.devices()
        } else {
            []
        }
        model.context = PaletteContext(
            flows: appModel?.currentFlows ?? [document.flow],
            openFlowID: document.flow.id,
            devices: devices
        )
    }
}

#Preview("Command palette") {
    CommandPalette(
        model: PaletteModel(mode: .commands, context: PalettePreview.context),
        onChoose: { _ in },
        onDismiss: {}
    )
    .padding(DesignTokens.Spacing.sp6)
    .background(DesignTokens.Colors.surfaceSunken)
}

#Preview("Find in Flow") {
    let model = PaletteModel(mode: .findInFlow, context: PalettePreview.context)
    CommandPalette(model: model, onChoose: { _ in }, onDismiss: {})
        .padding(DesignTokens.Spacing.sp6)
        .background(DesignTokens.Colors.surfaceSunken)
}
