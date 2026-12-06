// TableHeaderMenu — the Excel-style menu of one column (D-106; mockup 07 `.hmenu`), rendered from the pure
// `TableHeaderMenuState`: a Data grid column's type line, quiet (D-170), the two sort rows flush left (the owner's
// correction 1: no tick column; the active sort is accent text with a trailing checkmark), the condition (text and
// numbers: Condition and a value; dates: quick ranges and From / To; JSON: "Has key" and a hint, no list), the value
// checklist with its search, and Clear / Cancel / Apply. Sorting acts at once and closes the menu; the rest takes
// effect on Apply (↩), Cancel (⎋) discards.
//
// Keys: the search field holds focus (a number column's value field instead, the mockup's rule), so ↑ ↓ move a
// drawn highlight over the sort rows, the quick ranges, "Select all" and the values; Space ticks the highlighted row
// (otherwise it types a space); typing goes to the search; ↩ on a highlighted sort row sorts, on a range presses it,
// anywhere else applies; ⎋ cancels. Fields are escape-aware (`.escapeAction` / `.submitAction`, the FlowUI guide's
// pattern), so one ⎋ closes from a focused field.
//
// The menu draws at once; the checklist says "Loading values…" until the source answers, and the answer is taken
// only if it still answers the menu's current question (`TableHeaderMenuState.receive`), so a slow list never
// replaces a newer one. The source runs off the main actor (FlowStore reads), so typing never waits for it. Apply or ↩
// during a scoped search whose answer is still on the way waits for that answer ("Searching…"), then applies.
//
// Height: the host passes the room below the menu's top edge (`\.tableHeaderMenuAvailableHeight`); the menu measures
// its fixed part (everything but the value list) and gives the list what is left, never less than three rows
// (`TableHeaderMenuPlacement.listHeight`).

import FlowStore
import SwiftUI

struct TableHeaderMenu: View {
    @State var state: TableHeaderMenuState
    let sort: TableHeaderSort
    let tableFilters: [RowFilter]
    let values: (TableValueQuery) async -> TableValueList
    let onAction: (TableHeaderMenuAction) -> Void
    let onClose: () -> Void
    @State private var hasLoaded = false
    @State private var searchFocused = true
    @Environment(\.tableHeaderMenuAvailableHeight) private var availableHeight
    /// The menu's measured height and the value list's within it: their difference is the fixed part.
    @State private var menuHeight: CGFloat = 0
    @State private var shownListHeight: CGFloat = 0

    private typealias Size = DesignTokens.Metrics.HeaderMenu

    private var type: ColumnType {
        state.column.type
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let caption = state.column.typeCaption {
                // The Data grid column's type, which its header no longer shows (D-170).
                Text(caption)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .padding(.horizontal, DesignTokens.Spacing.sp1 + DesignTokens.Spacing.sp1 / 2)
                    .padding(.vertical, DesignTokens.Spacing.sp1)
                if state.canSort || state.canFilter {
                    TableMenuSeparator()
                }
            }
            if state.canSort {
                sortRow(ascending: true)
                sortRow(ascending: false)
                if state.canFilter {
                    TableMenuSeparator()
                }
            }
            if state.canFilter {
                condition
                // Under the fields it is about, so an unreadable day or number is seen where it was typed.
                ForEach([state.problem, state.keptNote].compactMap(\.self), id: \.self) { note in
                    FieldMessageText(text: note)
                        .padding(.horizontal, Size.padding)
                        .padding(.bottom, DesignTokens.Spacing.sp1)
                }
                if state.hasChecklist {
                    TableMenuSeparator()
                    checklist
                }
                footer
            }
        }
        .padding(Size.padding)
        .frame(width: Size.width)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { menuHeight = $0 }
        .appMenuSurface()
        .escapeAction { onClose() }
        .submitAction { requestApply() }
        .task(id: valueQuery) { await loadValues() }
        // Typing goes to the menu's fields while it is open, so the shell's bare "?" stands down.
        .holdsTextEntry(true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sort and filter \(state.column.title)")
        .accessibilityAddTraits(.isModal)
    }

    private var valueQuery: TableValueQuery? {
        state.hasChecklist ? state.valueQuery(tableFilters: tableFilters) : nil
    }

    private func loadValues() async {
        guard let query = valueQuery else { return }
        if hasLoaded {
            try? await Task.sleep(for: Size.searchDebounce)
        }
        guard !Task.isCancelled else { return }
        let list = await values(query)
        guard !Task.isCancelled else { return }
        if state.receive(list, for: query, tableFilters: tableFilters) {
            hasLoaded = true
            // An Apply that waited for this answer.
            var next = state
            let action = next.takeDeferredApply()
            state = next
            act(action)
        }
    }

    private func act(_ action: TableHeaderMenuAction) {
        guard action != .none else { return }
        onAction(action)
    }

    /// Apply / ↩ outside a highlighted row: now, or when the current search's answer lands.
    private func requestApply() {
        var next = state
        let action = next.requestApply()
        state = next
        act(action)
    }

    /// The value list's height: its usual height, or what the window leaves under the header (D-106).
    private var listHeight: CGFloat {
        TableHeaderMenuPlacement.listHeight(available: availableHeight, chrome: menuHeight - shownListHeight)
    }

    // MARK: Sort

    private func sortRow(ascending: Bool) -> some View {
        let isActive = sort == (ascending ? .ascending : .descending)
        let title = TableHeaderMenuState.sortTitle(ascending: ascending, type: type)
        return TableMenuRow(isHighlighted: state.highlight == .sort(ascending: ascending), hoverFill: true) {
            act(.sort(ascending: ascending))
        } label: { hovering in
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(title)
                    .foregroundStyle(hovering ? DesignTokens.Colors.textOnAccent
                        : (isActive ? DesignTokens.Colors.accent : DesignTokens.Colors.textPrimary))
                Spacer(minLength: 0)
                if isActive {
                    Image(systemName: "checkmark")
                        .font(DesignTokens.Typography.ui(Size.checkGlyph, weight: .semibold))
                        .foregroundStyle(hovering ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.accent)
                }
            }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: Condition

    @ViewBuilder private var condition: some View {
        switch type {
        case .text, .number: operatorRow
        case .datetime: dateRanges
        case .json: jsonKey
        case .boolean: EmptyView()
        }
    }

    /// The Condition popup's choices: "None" (text only), then the type's operators.
    private enum Choice: Hashable, Sendable {
        case none
        case op(RowFilter.Operator)
    }

    private var operatorRow: some View {
        let ops = TableHeaderCondition.operators(for: type)
        let items = (type == .text ? [PopupItem(Choice.none, title: "None")] : [])
            + ops.map { PopupItem(Choice.op($0), title: $0.label) }
        let op = state.condition.op
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                TableMenuLabel("Condition")
                PopupButton(
                    selection: Binding(
                        get: { op.map(Choice.op) ?? Choice.none },
                        set: { choice in
                            if case let .op(op)? = choice {
                                state.condition.op = op
                            } else {
                                state.condition.op = nil
                            }
                        }
                    ),
                    items: items, accessibilityLabel: "Condition"
                )
                .frame(width: (op?.valueCount ?? 0) > 0 ? Size.operatorWidth : nil)
                if let op, op.valueCount > 0 {
                    if state.focusesConditionValue {
                        // The mockup's rule: a number column's menu opens with the keyboard in this field.
                        EscapeAwareTextField(
                            placeholder: "number", text: $state.condition.value, bordered: true,
                            accessibilityName: "Value", focusOnAppear: true, onEscape: onClose,
                            onSubmit: { requestApply() }
                        )
                    } else {
                        RoundedTextField("text", text: $state.condition.value)
                            .accessibilityLabel("Value")
                    }
                }
            }
            if op?.valueCount == 2 {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    TableMenuLabel("and")
                    RoundedTextField("number", text: $state.condition.secondValue)
                        .accessibilityLabel("Second value")
                }
            }
        }
        .padding(.horizontal, Size.padding)
        .padding(.vertical, DesignTokens.Spacing.sp1)
    }

    private var dateRanges: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Grid(horizontalSpacing: DesignTokens.Spacing.sp1, verticalSpacing: DesignTokens.Spacing.sp1) {
                let ranges = TableHeaderCondition.quickRanges
                ForEach([0, 2], id: \.self) { start in
                    GridRow {
                        ForEach(ranges[start ..< start + 2], id: \.op) { range in
                            quickRange(range.op, title: range.title)
                        }
                    }
                }
            }
            HStack(spacing: DesignTokens.Spacing.sp1) {
                TableMenuLabel("From")
                RoundedTextField(Self.dayPlaceholder, text: dateBinding(\.from)).accessibilityLabel("From, a day")
            }
            HStack(spacing: DesignTokens.Spacing.sp1) {
                TableMenuLabel("To")
                RoundedTextField(Self.dayPlaceholder, text: dateBinding(\.to)).accessibilityLabel("To, a day")
            }
        }
        .padding(.horizontal, Size.padding)
        .padding(.vertical, DesignTokens.Spacing.sp1)
    }

    /// "2026-11-06 or 11/6/2026": both forms a From / To field reads.
    private static let dayPlaceholder = "2026-11-06 or \(TableDayInput.example(.current))"

    /// Typing a date clears the quick range.
    private func dateBinding(_ keyPath: WritableKeyPath<TableHeaderCondition, String>) -> Binding<String> {
        Binding(get: { state.condition[keyPath: keyPath] }, set: { text in
            state.condition[keyPath: keyPath] = text
            state.condition.range = nil
        })
    }

    private func quickRange(_ op: RowFilter.Operator, title: String) -> some View {
        let isOn = state.condition.range == op
        let isHighlighted = state.highlight == .range(op)
        return Button { state.pickRange(op) } label: {
            Text(title)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(isOn ? DesignTokens.Colors.accent : DesignTokens.Colors.textPrimary)
                .frame(maxWidth: .infinity, minHeight: Size.quickRangeHeight)
                .background(
                    DesignTokens.Colors.surface,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .strokeBorder(
                            isOn || isHighlighted ? DesignTokens.Colors.accent : DesignTokens.Colors.border,
                            lineWidth: isHighlighted ? Size.highlightStroke : DesignTokens.Metrics.hairline
                        )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var jsonKey: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                TableMenuLabel("Has key")
                RoundedTextField("flow", text: $state.condition.value).accessibilityLabel("Has key")
            }
            Text("A JSON column filters by key and has no value list. To sort or tick by a key’s values, "
                + "promote the key to a column.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Size.padding)
        .padding(.vertical, DesignTokens.Spacing.sp1)
    }

    // MARK: Checklist

    private var checklist: some View {
        TableValueChecklist(
            selection: state.selection,
            columnTitle: state.column.title,
            highlight: state.highlight,
            listHeight: listHeight,
            focusesSearch: type != .json && !state.focusesConditionValue,
            onTerm: { state.setTerm($0) },
            onToggle: { state.selection.toggle($0) },
            onToggleAll: { state.selection.toggleAll() },
            onMove: { state.move($0) },
            onSpace: { state.space() },
            onSubmit: {
                var next = state
                let action = next.submit()
                state = next
                act(action)
            },
            onEscape: onClose,
            onListHeight: { shownListHeight = $0 }
        )
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            TextButton("Clear") { act(.apply([])) }
                .disabled(state.ownFilters.isEmpty)
                .help("Remove every filter on this column")
            Spacer(minLength: 0)
            SecondaryButton("Cancel", density: .dense, action: onClose)
                .keyboardShortcut(.cancelAction)
            PrimaryButton("Apply", density: .dense) { requestApply() }
                .keyboardShortcut(.defaultAction)
                .disabled(!state.canApply)
                .help(state.applyHelp)
        }
        .padding(.top, DesignTokens.Spacing.sp2)
        .padding(.horizontal, DesignTokens.Spacing.sp1 / 2)
    }
}

/// The value checklist (D-106): "Search values", "Select all" with its count, one row per value with a right-aligned
/// row count, and the cap, scope and empty notes. Shared by the header menu and the Filter editor; it draws a
/// `TableValueSelection` and reports gestures.
struct TableValueChecklist: View {
    let selection: TableValueSelection
    let columnTitle: String
    var highlight: TableHeaderMenuItem?
    let listHeight: CGFloat
    var focusesSearch = true
    /// Main-actor closures: a `Binding` setter must be sendable on Catalyst.
    let onTerm: @MainActor (String) -> Void
    let onToggle: (String?) -> Void
    let onToggleAll: () -> Void
    var onMove: ((Int) -> Void)?
    var onSpace: (() -> Bool)?
    var onSubmit: () -> Void = {}
    let onEscape: () -> Void
    /// The scrolling list's height as laid out (0 while a note stands in for it), for a menu that fits it to the room.
    var onListHeight: ((CGFloat) -> Void)?

    private typealias Size = DesignTokens.Metrics.HeaderMenu

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            search
            if let failure = selection.list.failure {
                FieldMessageText(text: failure).padding(.horizontal, Size.padding)
            } else {
                allRow
                list
                ForEach([selection.capNote, selection.scopeHint].compactMap(\.self), id: \.self) { note in
                    Text(note)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Size.padding)
                        .padding(.top, DesignTokens.Spacing.sp1)
                }
            }
        }
    }

    private var search: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: "magnifyingglass")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            EscapeAwareTextField(
                placeholder: selection.type == .datetime ? "Search days" : "Search values",
                text: Binding(get: { selection.term }, set: onTerm),
                fontSize: DesignTokens.Typography.fsSM,
                accessibilityName: "Search values",
                focusOnAppear: focusesSearch,
                onEscape: onEscape,
                onMove: onMove,
                onSubmit: onSubmit,
                onSpace: onSpace
            )
        }
        .padding(.horizontal, DesignTokens.Spacing.sp1 + DesignTokens.Spacing.sp1 / 2)
        .frame(height: Size.rowHeight)
        .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control).strokeBorder(DesignTokens.Colors.border)
        }
        .padding(.horizontal, Size.padding)
        .padding(.vertical, DesignTokens.Spacing.sp1)
    }

    private var allRow: some View {
        TableMenuRow(isHighlighted: highlight == .all, action: onToggleAll) { _ in
            HStack(spacing: DesignTokens.Spacing.sp2) {
                TableCheckBox(check: selection.allCheck)
                Text(selection.allTitle).fontWeight(DesignTokens.Typography.weightMedium)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(selection.allSubtitle).foregroundStyle(DesignTokens.Colors.textTertiary)
                Spacer(minLength: 0)
                if let count = selection.allCount {
                    Text(count.formatted()).foregroundStyle(DesignTokens.Colors.textTertiary).monospacedDigit()
                }
            }
        }
        .accessibilityLabel("\(selection.allTitle), \(selection.allSubtitle)")
        .accessibilityValue(Self.spoken(selection.allCheck))
    }

    @ViewBuilder private var list: some View {
        let entries = selection.entries
        if let note = selection.loadingNote ?? selection.emptyNote {
            Text(note)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .padding(.horizontal, Size.padding)
                .padding(.vertical, DesignTokens.Spacing.sp3)
        } else {
            // An explicit height: a list capped only by `maxHeight` inside a popover measures as empty (FlowUI guide).
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Identity by exact key: "Café" and "Cafe" + U+0301 are two rows.
                        ForEach(entries, id: \.key) { entry in
                            valueRow(entry).id(entry.key)
                        }
                    }
                }
                .frame(height: min(listHeight, CGFloat(entries.count) * Size.rowHeight))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onListHeight?($0) }
                .onDisappear { onListHeight?(0) }
                .onChange(of: highlight) { _, item in
                    if case let .value(key)? = item {
                        proxy.scrollTo(key)
                    }
                }
            }
            .accessibilityLabel("Values of \(columnTitle)")
        }
    }

    private func valueRow(_ entry: TableValueItem) -> some View {
        let label = TableValueLabel.full(entry.value, type: selection.type)
        let isOn = selection.isOn(entry.value)
        let muted = entry.value == nil || entry.count < 1
        return TableMenuRow(isHighlighted: highlight == .value(entry.key)) {
            onToggle(entry.value)
        } label: { _ in
            HStack(spacing: DesignTokens.Spacing.sp2) {
                TableCheckBox(check: isOn ? .on : .off)
                Text(label)
                    .foregroundStyle(muted ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: DesignTokens.Spacing.sp1)
                Text(entry.count.formatted()).foregroundStyle(DesignTokens.Colors.textTertiary).monospacedDigit()
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue("\(isOn ? "ticked" : "not ticked"), \(entry.count) \(entry.count == 1 ? "row" : "rows")")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    static func spoken(_ check: TableValueSelection.Check) -> String {
        switch check {
        case .on: "ticked"
        case .off: "not ticked"
        case .mixed: "partly ticked"
        }
    }
}

/// One row of the menu: a sort row (accent fill under the pointer, as a menu item) or a checklist row (a quiet hover
/// fill); the keyboard highlight is drawn by hand since focus stays in the search field.
struct TableMenuRow<Label: View>: View {
    let isHighlighted: Bool
    var hoverFill = false
    let action: () -> Void
    @ViewBuilder let label: (_ hovering: Bool) -> Label
    @State private var hovering = false

    init(
        isHighlighted: Bool, hoverFill: Bool = false, action: @escaping () -> Void,
        @ViewBuilder label: @escaping (_ hovering: Bool) -> Label
    ) {
        self.isHighlighted = isHighlighted
        self.hoverFill = hoverFill
        self.action = action
        self.label = label
    }

    var body: some View {
        Button(action: action) {
            label(hoverFill && hovering)
                .font(DesignTokens.Typography.subtitle)
                .padding(.horizontal, DesignTokens.Spacing.sp1 + DesignTokens.Spacing.sp1 / 2)
                .frame(maxWidth: .infinity, minHeight: DesignTokens.Metrics.HeaderMenu.rowHeight, alignment: .leading)
                .background(fill, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill))
                .overlay {
                    if isHighlighted {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                            .strokeBorder(
                                DesignTokens.Colors.accent, lineWidth: DesignTokens.Metrics.HeaderMenu.highlightStroke
                            )
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var fill: Color {
        if hoverFill, hovering {
            return DesignTokens.Colors.accent
        }
        if isHighlighted {
            return DesignTokens.Colors.surfaceActive
        }
        return hovering ? DesignTokens.Colors.surfaceHover : .clear
    }
}

/// A checklist tick box: ticked, empty, or mixed ("Select all" over part of the list).
struct TableCheckBox: View {
    let check: TableValueSelection.Check

    private typealias Size = DesignTokens.Metrics.HeaderMenu

    var body: some View {
        let filled = check != .off
        RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
            .fill(filled ? DesignTokens.Colors.accent : DesignTokens.Colors.surface)
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                    .strokeBorder(filled ? DesignTokens.Colors.accent : DesignTokens.Colors.borderStrong)
            }
            .overlay {
                if filled {
                    Image(systemName: check == .mixed ? "minus" : "checkmark")
                        .font(DesignTokens.Typography.ui(Size.checkGlyph, weight: .bold))
                        .foregroundStyle(DesignTokens.Colors.textOnAccent)
                }
            }
            .frame(width: Size.checkboxSize, height: Size.checkboxSize)
            .accessibilityHidden(true)
    }
}

/// A row label in the menu ("Condition", "From", "To", "Has key").
struct TableMenuLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(width: DesignTokens.Metrics.HeaderMenu.labelWidth, alignment: .leading)
    }
}

/// The hairline between the menu's parts.
struct TableMenuSeparator: View {
    var body: some View {
        DesignTokens.Colors.border
            .frame(height: DesignTokens.Metrics.hairline)
            .padding(.vertical, DesignTokens.Spacing.sp1)
            .padding(.horizontal, DesignTokens.Spacing.sp1 / 2)
    }
}

#Preview("Header menu") {
    let columns = TableFilterColumn(id: "room", title: "room", type: .text, isIdentifier: true)
    ControlPreviewPair {
        TableHeaderMenu(
            state: TableHeaderMenuState(column: columns, filters: [], canSort: true),
            sort: .ascending, tableFilters: [],
            values: { _ in
                TableValueList(
                    items: [
                        TableValueItem(value: "Den", count: 4987), TableValueItem(value: "Kitchen", count: 6960),
                        TableValueItem(value: nil, count: 12),
                    ],
                    distinctCount: 3, isCapped: false, rowCount: 11959
                )
            },
            onAction: { _ in }, onClose: {}
        )
    }
}
