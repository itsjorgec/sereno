// ActionPalette — the minimal Add Action palette for `EditorDocument.paletteRequest` (DESIGN §5 "Add": 560 pt
// wide, top at 16% of the window height, grouped by category, ↑↓ ↩ ⎋). The full ⌘K palette with Flows,
// devices, commands and find mode is task 6.13.

import FlowEngine
import SwiftUI

/// Filtering for the palette: the 11 types in tray order, grouped by category (`ActionType.allCases` order).
enum ActionPaletteItems {
    /// The types matching `query` (label, raw value or description; case-insensitive), in declaration order.
    static func matching(_ query: String) -> [ActionType] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return ActionType.allCases }
        return ActionType.allCases.filter { type in
            type.label.lowercased().contains(needle) || type.rawValue.contains(needle)
                || type.summaryDescription.lowercased().contains(needle)
        }
    }

    /// `types` grouped by category, categories in declaration order.
    static func grouped(_ types: [ActionType]) -> [(category: ActionCategory, types: [ActionType])] {
        ActionCategory.allCases.compactMap { category in
            let members = types.filter { $0.category == category }
            return members.isEmpty ? nil : (category, members)
        }
    }
}

/// The palette card; `onChoose` receives the type, `onDismiss` closes it.
struct ActionPalette: View {
    let onChoose: (ActionType) -> Void
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var results: [ActionType] {
        ActionPaletteItems.matching(query)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                TextField("Add action…", text: $query)
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsLG))
                    .focused($searchFocused)
                    .onSubmit(chooseHighlighted)
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.escape) {
                        onDismiss()
                        return .handled
                    }
            }
            .padding(DesignTokens.Spacing.sp3)
            ShellHairline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(ActionPaletteItems.grouped(results), id: \.category) { group in
                        Text(group.category.label.uppercased())
                            .font(DesignTokens.Typography.ui(
                                DesignTokens.Typography.fsXS, weight: DesignTokens.Typography.weightSemibold
                            ))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(.horizontal, DesignTokens.Spacing.sp3)
                            .padding(.top, DesignTokens.Spacing.sp2)
                        ForEach(group.types, id: \.self) { type in
                            row(type)
                        }
                    }
                    if results.isEmpty {
                        Text("No action matches “\(query)”.")
                            .font(DesignTokens.Typography.subtitle)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .padding(DesignTokens.Spacing.sp3)
                    }
                }
                .padding(.bottom, DesignTokens.Spacing.sp2)
            }
            .frame(maxHeight: DesignTokens.Metrics.rowHeight * 14)
        }
        .frame(width: ShellMetrics.paletteWidth)
        .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: ShellMetrics.hairline)
        )
        .tokenShadow(.popover)
        .onAppear { searchFocused = true }
        .onChange(of: query) { highlighted = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Add action")
    }

    private func row(_ type: ActionType) -> some View {
        let isHighlighted = results.firstIndex(of: type) == highlighted
        return Button {
            onChoose(type)
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                    .fill(DesignTokens.Colors.category(type.category))
                    .frame(width: DesignTokens.Metrics.nodeStripeWidth, height: DesignTokens.Spacing.sp5)
                Text(type.label)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(type.summaryDescription)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .background(isHighlighted ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        guard !results.isEmpty else { return .handled }
        highlighted = (highlighted + delta + results.count) % results.count
        return .handled
    }

    private func chooseHighlighted() {
        guard results.indices.contains(highlighted) else { return }
        onChoose(results[highlighted])
    }
}

/// The palette placed per DESIGN §5 over a scrim; a click outside dismisses.
struct ActionPaletteOverlay: View {
    let document: EditorDocument

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                DesignTokens.Colors.scrim
                    .ignoresSafeArea()
                    .onTapGesture { document.paletteRequest = nil }
                    .accessibilityHidden(true)
                ActionPalette(
                    onChoose: { document.choosePaletteItem($0) },
                    onDismiss: { document.paletteRequest = nil }
                )
                .padding(.top, proxy.size.height * ShellMetrics.paletteTopFraction)
            }
        }
    }
}

#Preview("Action palette") {
    ActionPalette(onChoose: { _ in }, onDismiss: {})
        .padding(DesignTokens.Spacing.sp6)
        .background(DesignTokens.Colors.surfaceSunken)
}
