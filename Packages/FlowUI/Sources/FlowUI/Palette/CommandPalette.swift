// CommandPalette — the ⌘K palette (DESIGN §5 "Add" / "Find", component #9): 560 pt wide, top at 16 % of the
// window, fuzzy search grouped Actions · Flows · Devices · Commands with right-aligned shortcut hints, find mode
// for ⌘F / ⌘⇧F, ↑↓ ↩ ⎋. `PaletteOverlay` owns the request semantics (document or model); `PaletteOverlaySlot`
// is the shell's mount point.
//
// ⎋ closes the palette two ways, both ending in the idempotent `PaletteOverlay.dismiss`: the search field's
// `onKeyPress(.escape)`, and a hidden zero-size `.cancelAction` button in the overlay (a `UIKeyCommand` on
// Catalyst, the path the app's sheets use), because `onKeyPress` alone did not see ⎋ on Catalyst. Neither has
// priority over the text system, so ⎋ during IME composition still cancels the composition first.
// `ShellKeyCommands` removes its own bare ⎋ while a palette is up so this is the window's only ⎋ command.

import DeviceKit
import FlowEngine
import SwiftUI

/// The palette card over a `PaletteModel`.
struct CommandPalette: View {
    let model: PaletteModel
    let onChoose: (PaletteItem) -> Void
    let onDismiss: () -> Void

    @FocusState private var searchFocused: Bool
    /// The row the pointer last highlighted (D-56); the auto-scroll skips it so hovering never scrolls the list.
    @State private var pointerRow: PaletteItem.ID?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            searchField
            ShellHairline()
            if let hint = model.hint {
                Text(hint)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .padding(.horizontal, DesignTokens.Spacing.sp3)
                    .padding(.top, DesignTokens.Spacing.sp2)
            }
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
        .accessibilityLabel(model.effectiveMode.placeholder)
    }

    private var searchField: some View {
        @Bindable var model = model
        return HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField(model.effectiveMode.placeholder, text: $model.query)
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
                if let id = model.highlightedItem?.id, id != pointerRow {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private var emptyMessage: String {
        switch model.effectiveMode {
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
        .onContinuousHover { phase in
            if case .active = phase, model.highlightedItem != item {
                pointerRow = item.id
                model.highlight(item)
            }
        }
        .help(item.type.map(Self.tooltip(for:)) ?? "")
    }

    /// The Add Action row tooltip (D-51; the tray shows the D-52 hover card instead): "Notify — Sends a local macOS
    /// notification."
    static func tooltip(for type: ActionType) -> String {
        "\(type.label) — \(type.summaryDescription)"
    }

    /// The row's leading element (D-59): the action's icon tile at the row size, or the group symbol in a
    /// column of the same width so every title lines up.
    @ViewBuilder
    private func marker(for item: PaletteItem) -> some View {
        switch item.leading {
        case let .actionIcon(type):
            ActionIconTile(type: type, size: Self.leadingSize, glyphSize: DesignTokens.Typography.fsSM)
        case let .symbol(name):
            Image(systemName: name)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: Self.leadingSize)
                .accessibilityHidden(true)
        }
    }

    /// The leading column's width and the action tile's side: 20 pt in the 28 pt row.
    static let leadingSize = DesignTokens.Spacing.sp5

    private func move(_ delta: Int) -> KeyPress.Result {
        pointerRow = nil
        model.move(delta)
        return .handled
    }
}

/// The palette placed per DESIGN §5 over a scrim; a click outside dismisses. Mounted by `PaletteOverlaySlot`
/// while a request is set: on the open document (`document`, may carry a canvas anchor) or on the model
/// (`document == nil`: Flows · Devices · Commands, no insertion).
struct PaletteOverlay: View {
    let appModel: AppModel?
    let document: EditorDocument?
    var relay: MenuActionRelay = .shared

    @State private var model = PaletteModel(mode: .commands)
    @State private var fallbackLauncher = PaletteLauncher()

    private var launcher: PaletteLauncher {
        appModel?.palette ?? fallbackLauncher
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                DesignTokens.Colors.scrim
                    .ignoresSafeArea()
                    .onTapGesture(perform: dismiss)
                    .accessibilityHidden(true)
                Button("Close Palette", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
                CommandPalette(
                    model: model,
                    onChoose: { PaletteActions.perform($0.choice, document: document, model: appModel, relay: relay) },
                    onDismiss: dismiss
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

    /// Clears the request that showed the palette.
    private func dismiss() {
        document?.paletteRequest = nil
        appModel?.palette.request = nil
    }

    private func apply() {
        let request = document?.paletteRequest ?? appModel?.palette.request ?? PaletteRequest()
        model.context = context(devices: model.context.devices)
        model.setMode(PaletteLauncher.mode(for: request, requested: launcher.consume()))
    }

    private func context(devices: [Device]) -> PaletteContext {
        PaletteContext(
            flows: appModel?.currentFlows ?? document.map { [$0.flow] } ?? [],
            openFlowID: document?.flow.id,
            devices: devices,
            disabledCommands: Set(MenuCommand.allCases.filter { !relay.isEnabled($0) })
        )
    }

    private func refreshContext() async {
        let devices: [Device] = if let hub = await appModel?.runtime.deviceHub {
            await hub.devices()
        } else {
            []
        }
        model.context = context(devices: devices)
    }
}

/// The shell's `palette` overlay mount (replaces `ActionPaletteOverlay(document:)`): shows the palette while
/// the open document has a `paletteRequest` (document mode) or the model has a `palette.request` (model mode).
struct PaletteOverlaySlot: View {
    let model: AppModel

    var body: some View {
        if let document = model.document, document.paletteRequest != nil {
            PaletteOverlay(appModel: model, document: document)
        } else if model.palette.request != nil {
            PaletteOverlay(appModel: model, document: nil)
        }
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

#Preview("No Flow open — hint") {
    let model = PaletteModel(mode: .add, context: PaletteContext(
        flows: PalettePreview.context.flows, devices: PalettePreview.context.devices
    ))
    CommandPalette(model: model, onChoose: { _ in }, onDismiss: {})
        .padding(DesignTokens.Spacing.sp6)
        .background(DesignTokens.Colors.surfaceSunken)
}
