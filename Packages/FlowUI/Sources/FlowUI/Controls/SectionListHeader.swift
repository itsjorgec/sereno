// SectionListHeader — the one header row of every section list page (D-78): title · search field · filters (natural
// width: the shared Filter button of D-103 first, then a section's own popups) · flexible space · count · secondary
// actions · the primary "Add <noun>" button (D-73). `SectionCount` is the count wording: "No tables", "1 table",
// "3 tables", and "2 of 3 tables" only while a search or filter narrows; `SectionNoMatch` the empty result's title.

import SwiftUI

/// The count label wording of D-78, pure so tests pin it.
enum SectionCount {
    static func text(shown: Int, total: Int, singular: String, plural: String, filtered: Bool) -> String {
        if filtered {
            return "\(shown) of \(total) \(total == 1 ? singular : plural)"
        }
        switch total {
        case 0: return "No \(plural)"
        case 1: return "1 \(singular)"
        default: return "\(total) \(plural)"
        }
    }

    /// Whether `search` (trimmed) narrows a list.
    static func isSearching(_ search: String) -> Bool {
        !search.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// The title over a table the search and filters narrowed to nothing (D-103), pure so tests pin it.
enum SectionNoMatch {
    static func title(plural: String, search: String, hasFilters: Bool) -> String {
        let term = search.trimmingCharacters(in: .whitespaces)
        return switch (term.isEmpty, hasFilters) {
        case (false, false): "No \(plural) match “\(search)”"
        case (false, true): "No \(plural) match “\(search)” and the filters"
        case (true, _): "No \(plural) match the filters"
        }
    }
}

struct SectionListHeader<Filters: View, Secondary: View>: View {
    let title: String
    @Binding var search: String
    let searchPlaceholder: String
    /// `nil` hides the count (a page that has not loaded yet).
    let count: String?
    let addNoun: String
    let addHelp: String?
    let addEnabled: Bool
    let onAdd: () -> Void
    var onSearchFocusChange: (Bool) -> Void
    @ViewBuilder var filters: () -> Filters
    @ViewBuilder var secondary: () -> Secondary

    init(
        title: String, search: Binding<String>, searchPlaceholder: String, count: String?,
        addNoun: String, addHelp: String? = nil, addEnabled: Bool = true, onAdd: @escaping () -> Void,
        onSearchFocusChange: @escaping (Bool) -> Void = { _ in },
        @ViewBuilder filters: @escaping () -> Filters, @ViewBuilder secondary: @escaping () -> Secondary
    ) {
        self.title = title
        _search = search
        self.searchPlaceholder = searchPlaceholder
        self.count = count
        self.addNoun = addNoun
        self.addHelp = addHelp
        self.addEnabled = addEnabled
        self.onAdd = onAdd
        self.onSearchFocusChange = onSearchFocusChange
        self.filters = filters
        self.secondary = secondary
    }

    var body: some View {
        DataToolbar {
            Text(title)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            SectionSearchField(placeholder: searchPlaceholder, text: $search, onFocusChange: onSearchFocusChange)
            filters()
            Spacer(minLength: DesignTokens.Spacing.sp2)
            if let count {
                Text(count)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .monospacedDigit()
            }
            secondary()
            PrimaryAddButton(noun: addNoun, help: addHelp, action: onAdd)
                .disabled(!addEnabled)
        }
    }
}

extension SectionListHeader where Secondary == EmptyView {
    init(
        title: String, search: Binding<String>, searchPlaceholder: String, count: String?,
        addNoun: String, addHelp: String? = nil, addEnabled: Bool = true, onAdd: @escaping () -> Void,
        onSearchFocusChange: @escaping (Bool) -> Void = { _ in },
        @ViewBuilder filters: @escaping () -> Filters
    ) {
        self.init(
            title: title, search: search, searchPlaceholder: searchPlaceholder, count: count, addNoun: addNoun,
            addHelp: addHelp, addEnabled: addEnabled, onAdd: onAdd, onSearchFocusChange: onSearchFocusChange,
            filters: filters, secondary: { EmptyView() }
        )
    }
}

extension SectionListHeader where Filters == EmptyView {
    init(
        title: String, search: Binding<String>, searchPlaceholder: String, count: String?,
        addNoun: String, addHelp: String? = nil, addEnabled: Bool = true, onAdd: @escaping () -> Void,
        onSearchFocusChange: @escaping (Bool) -> Void = { _ in },
        @ViewBuilder secondary: @escaping () -> Secondary
    ) {
        self.init(
            title: title, search: search, searchPlaceholder: searchPlaceholder, count: count, addNoun: addNoun,
            addHelp: addHelp, addEnabled: addEnabled, onAdd: onAdd, onSearchFocusChange: onSearchFocusChange,
            filters: { EmptyView() }, secondary: secondary
        )
    }
}

extension SectionListHeader where Filters == EmptyView, Secondary == EmptyView {
    init(
        title: String, search: Binding<String>, searchPlaceholder: String, count: String?,
        addNoun: String, addHelp: String? = nil, addEnabled: Bool = true, onAdd: @escaping () -> Void,
        onSearchFocusChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.init(
            title: title, search: search, searchPlaceholder: searchPlaceholder, count: count, addNoun: addNoun,
            addHelp: addHelp, addEnabled: addEnabled, onAdd: onAdd, onSearchFocusChange: onSearchFocusChange,
            filters: { EmptyView() }, secondary: { EmptyView() }
        )
    }
}

/// The header's search field: magnifier, plain field, clear button, ⎋ clears (the Data toolbar's field at the
/// `sectionSearchWidth` token).
private struct SectionSearchField: View {
    let placeholder: String
    @Binding var text: String
    var onFocusChange: (Bool) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: "magnifyingglass")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.body)
                .focused($focused)
                .onKeyPress(.escape) {
                    text = ""
                    focused = false
                    return .handled
                }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(width: DesignTokens.Metrics.sectionSearchWidth, height: DesignTokens.Metrics.rowHeight)
        .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(focused ? DesignTokens.Colors.accent : DesignTokens.Colors.border, lineWidth: 1)
        )
        .onChange(of: focused) { _, isFocused in onFocusChange(isFocused) }
        .holdsTextEntry(focused)
        .accessibilityLabel(placeholder)
    }
}

#Preview("Section header") {
    @Previewable @State var search = ""
    @Previewable @State var room: String?
    ControlPreviewPair {
        VStack(spacing: DesignTokens.Spacing.sp4) {
            SectionListHeader(
                title: "Credentials", search: $search, searchPlaceholder: "Search credentials",
                count: SectionCount.text(
                    shown: 3,
                    total: 3,
                    singular: "credential",
                    plural: "credentials",
                    filtered: false
                ),
                addNoun: "credential", onAdd: {}
            )
            SectionListHeader(
                title: "Devices", search: $search, searchPlaceholder: "Search devices",
                count: SectionCount.text(shown: 2, total: 9, singular: "device", plural: "devices", filtered: true),
                addNoun: "device", onAdd: {},
                filters: {
                    PopupButton(
                        selection: $room, items: ["Kitchen", "Hall"].map { PopupItem($0, title: $0) },
                        placeholder: "All rooms", accessibilityLabel: "Room"
                    )
                },
                secondary: { SecondaryButton("Import…") {} }
            )
        }
    }
    .frame(width: DesignTokens.Metrics.minimumWindow.width * 1.2)
}
