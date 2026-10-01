// ReferenceAutocompleteView — the caret-anchored reference autocomplete popover (DESIGN §8, §12 #17; mockup 02
// `#ac`). SwiftUI over `AutocompleteModel`; the UIKit template editor hosts it in a `UIHostingController` and
// drives it from its key commands. Mouse: hover selects, click accepts.

import FlowEngine
import SwiftUI

/// The popover's sizing and placement math (pure, so it is tested without a window).
public enum AutocompleteLayout {
    public static let defaultWidth: CGFloat = 420
    public static let widthRange: ClosedRange<CGFloat> = 320 ... 520
    public static let maxVisibleRows = 10
    /// Gap between the caret and the popover, and the minimum gap to the window edge.
    public static let caretGap: CGFloat = 4
    public static let edgeMargin: CGFloat = 8

    /// Rows shown before the list scrolls.
    public static func visibleRows(itemCount: Int) -> Int {
        min(max(itemCount, 0), maxVisibleRows)
    }

    /// The list's height: the visible rows at `rowHeight` plus the list padding.
    public static func listHeight(itemCount: Int, rowHeight: CGFloat, padding: CGFloat) -> CGFloat {
        CGFloat(visibleRows(itemCount: itemCount)) * rowHeight + 2 * padding
    }

    /// The popover width: the default, or what the window leaves, never past the maximum.
    public static func width(windowWidth: CGFloat) -> CGFloat {
        min(defaultWidth, widthRange.upperBound, windowWidth - 2 * edgeMargin)
    }

    /// True when the popover goes above the caret: it does not fit below, and fits above or has more room there.
    public static func placesAbove(
        caretMinY: CGFloat, caretMaxY: CGFloat, height: CGFloat, windowHeight: CGFloat
    ) -> Bool {
        let below = windowHeight - edgeMargin - (caretMaxY + caretGap)
        let above = (caretMinY - caretGap) - edgeMargin
        if height <= below {
            return false
        }
        return height <= above || above > below
    }

    /// The popover's top edge, kept inside the window.
    public static func originY(
        caretMinY: CGFloat, caretMaxY: CGFloat, height: CGFloat, windowHeight: CGFloat
    ) -> CGFloat {
        let above = placesAbove(caretMinY: caretMinY, caretMaxY: caretMaxY, height: height, windowHeight: windowHeight)
        let y = above ? caretMinY - caretGap - height : caretMaxY + caretGap
        return min(max(edgeMargin, y), max(edgeMargin, windowHeight - edgeMargin - height))
    }
}

/// The autocomplete popover content: group header, optional "declared shape" label, 28 pt rows (10 before it
/// scrolls), key hints.
public struct ReferenceAutocompleteView: View {
    /// Popover width limits (320–520 pt, 420 by default).
    public static let widthRange = AutocompleteLayout.widthRange
    /// The list's maximum height before it scrolls (10 rows plus padding).
    public static let maxListHeight: CGFloat = AutocompleteLayout.listHeight(
        itemCount: AutocompleteLayout.maxVisibleRows, rowHeight: DesignTokens.Metrics.rowHeight,
        padding: DesignTokens.Spacing.sp1
    )

    let model: AutocompleteModel
    let width: CGFloat
    let onAccept: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme

    /// - Parameters:
    ///   - model: the state machine; the view only reads it and selects rows on hover.
    ///   - width: clamped to ``widthRange``.
    ///   - onAccept: called with the clicked row's index; the editor applies `model.accept(at:)`.
    public init(
        model: AutocompleteModel,
        width: CGFloat = AutocompleteLayout.defaultWidth,
        onAccept: @escaping (Int) -> Void
    ) {
        self.model = model
        self.width = min(max(width, Self.widthRange.lowerBound), Self.widthRange.upperBound)
        self.onAccept = onAccept
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if model.isShowingDeclaredShape {
                declaredLabel
            }
            if model.items.isEmpty {
                emptyState
            } else {
                list
            }
            Divider().overlay(DesignTokens.Colors.border)
            footer
        }
        .frame(width: width, alignment: .leading)
        .background(DesignTokens.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1)
        )
        .tokenShadow(.popover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reference autocomplete")
    }

    private var header: some View {
        Text(model.headerTitle.uppercased())
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .padding(.top, DesignTokens.Spacing.sp2)
            .padding(.bottom, 3)
    }

    private var declaredLabel: some View {
        Text(AutocompleteModel.declaredBadge)
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(DesignTokens.Colors.surfaceActive, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill))
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .padding(.bottom, DesignTokens.Spacing.sp1)
            .accessibilityLabel("Suggestions come from the declared output shape")
    }

    private var emptyState: some View {
        Text(model.emptyMessage)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(maxWidth: .infinity, minHeight: DesignTokens.Metrics.rowHeight, alignment: .leading)
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .padding(.vertical, DesignTokens.Spacing.sp1)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // One identity per row, the item's: the ForEach id is also the scroll target. A second, positional
                // `.id(index)` here made the lazy stack keep the previous level's rows on screen after → / typing
                // changed the list, while ↑↓ moved an invisible selection (task 6.14d).
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        ReferenceAutocompleteRow(
                            item: item,
                            term: model.term,
                            isSelected: index == model.selectedIndex,
                            accentSoft: DesignTokens.Colors.accentSoft(for: colorScheme)
                        )
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside {
                                model.select(index: index)
                            }
                        }
                        .onTapGesture { onAccept(index) }
                    }
                }
                .padding(DesignTokens.Spacing.sp1)
            }
            .frame(height: AutocompleteLayout.listHeight(
                itemCount: model.items.count, rowHeight: DesignTokens.Metrics.rowHeight,
                padding: DesignTokens.Spacing.sp1
            ))
            .onChange(of: model.selectedItem?.id) { _, id in
                if let id {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private var footer: some View {
        let keys: [(String, String)] = switch model.mode {
        case .filter: [("↑↓", "move"), ("↩", "insert"), ("⎋", "close")]
        case .path: [("↑↓", "move"), ("→", "drill"), ("←", "back"), ("↩", "insert"), ("|", "filters"), ("⎋", "close")]
        }
        return HStack(spacing: 5) {
            ForEach(keys, id: \.0) { key, label in
                HStack(spacing: 2) {
                    Text(key)
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS, weight: .medium))
                        .padding(.horizontal, 3)
                        .background(
                            DesignTokens.Colors.surfaceActive,
                            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                        )
                    Text(label)
                }
            }
        }
        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .padding(.vertical, 5)
        .accessibilityHidden(true)
    }
}

/// One 28 pt row: label (fuzzy matches bold), detail, value preview, type badge, drill chevron (mockup 02).
struct ReferenceAutocompleteRow: View {
    let item: AutocompleteItem
    let term: String
    let isSelected: Bool
    let accentSoft: Color

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                label
                if let detail = item.detail {
                    Text(detail)
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                        .layoutPriority(-0.5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let preview = item.valuePreview {
                Text(preview)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 140, alignment: .trailing)
                    .layoutPriority(-1)
            }
            if let badge = item.typeBadge {
                Text(badge)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textTertiary)
                .opacity(item.isDrillable ? 1 : 0)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(height: DesignTokens.Metrics.rowHeight)
        .background(
            isSelected ? DesignTokens.Colors.accent : Color.clear,
            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var secondary: Color {
        isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textSecondary
    }

    private var label: some View {
        let matched = Set(FuzzyMatch.matchedOffsets(term, item.label))
        var text = AttributedString()
        for (offset, character) in item.label.enumerated() {
            var piece = AttributedString(String(character))
            if matched.contains(offset) {
                piece.font = DesignTokens.Typography.mono(DesignTokens.Typography.fsMD).weight(.semibold)
                piece.foregroundColor = isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.accent
            }
            text += piece
        }
        return Text(text)
            .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
            .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textPrimary)
            .lineLimit(1)
            .layoutPriority(1)
    }
}

// MARK: - Previews

@MainActor
private func previewModel(_ text: String) -> AutocompleteModel {
    let model = AutocompleteModel(context: TemplateFixtures.context)
    model.update(text: text, caret: text.utf16.count)
    return model
}

#Preview("Roots — light") {
    ReferenceAutocompleteView(model: previewModel("{{ "), onAccept: { _ in })
        .padding()
        .background(DesignTokens.Colors.surface)
        .preferredColorScheme(.light)
}

#Preview("Drill-in — dark") {
    ReferenceAutocompleteView(model: previewModel("{{ weather.body.m"), onAccept: { _ in })
        .padding()
        .background(DesignTokens.Colors.surface)
        .preferredColorScheme(.dark)
}

#Preview("Declared shape — light") {
    ReferenceAutocompleteView(model: previewModel("{{ save_row."), onAccept: { _ in })
        .padding()
        .background(DesignTokens.Colors.surface)
        .preferredColorScheme(.light)
}

#Preview("Filters — dark") {
    ReferenceAutocompleteView(model: previewModel("{{ trigger.value | r"), onAccept: { _ in })
        .padding()
        .background(DesignTokens.Colors.surface)
        .preferredColorScheme(.dark)
}

#Preview("No matches — light") {
    ReferenceAutocompleteView(model: previewModel("{{ zzz"), onAccept: { _ in })
        .padding()
        .background(DesignTokens.Colors.surface)
        .preferredColorScheme(.light)
}
