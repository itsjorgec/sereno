// DocsSection — the main-area slot for the Docs sidebar row (ADR 0043 §5, D-177, mockup 12): the page list column
// (`sidebar.w` on `surfaceSunken`: "Search Docs" on top, then the sections as disclosure groups with their page
// counts, or the search results while the field has text, D-173) beside the reading column (`DocPageView`). Links
// inside a page and search results open pages through `AppModel.showDocs(_:)`, so each is one Back / Forward entry
// (D-101); `https` links go to the browser from `DocInlineText`.

import DocsKit
import SwiftUI

struct DocsSection: View {
    let model: AppModel

    var body: some View {
        let docs = model.docsModel
        HStack(spacing: 0) {
            DocsPageList(model: model, docs: docs)
                .frame(width: DesignTokens.Metrics.sidebarWidth)
                .background(DesignTokens.Colors.surfaceSunken)
                .overlay(alignment: .trailing) { ShellHairline(axis: .vertical) }
            DocPageView(
                docs: docs,
                onOpenExample: { model.openDocsExample($0) },
                onStartHere: { model.showDocs(.page(DocTopic.startPageID)) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.docLinkHandler, DocLinkHandler { [model] target in
            guard let route = model.docsModel.route(for: target) else { return }
            model.showDocs(route)
        })
        .task { docs.start() }
    }
}

/// The page list column: the search field, then the tree or the results (D-173, D-177).
struct DocsPageList: View {
    let model: AppModel
    let docs: DocsModel
    @State private var searchFocused = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var docs = docs
        VStack(spacing: 0) {
            searchField($docs.searchText)
                .padding(DesignTokens.Spacing.sp2)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if docs.isSearching {
                            results
                        } else {
                            tree
                        }
                    }
                    .padding(.horizontal, DesignTokens.Spacing.sp2)
                    .padding(.bottom, DesignTokens.Spacing.sp2)
                }
                .onChange(of: docs.selectedResult) { _, selected in
                    scroller.scrollTo(selected)
                }
            }
            if docs.isSearching {
                ShellHairline()
                Text("↑ ↓ move   ↩ open   ⎋ clear")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .padding(.horizontal, DesignTokens.Spacing.sp3)
                    .padding(.vertical, DesignTokens.Spacing.sp1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: docs.searchFocusRequest) { searchFocused = true }
        .onChange(of: searchFocused) { _, focused in model.isEditingText = focused }
        .onDisappear {
            if searchFocused {
                model.isEditingText = false
            }
        }
    }

    // MARK: Search field

    private func searchField(_ text: Binding<String>) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Image(systemName: "magnifyingglass")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            EscapeAwareTextField(
                placeholder: "Search Docs",
                text: text,
                fontSize: DesignTokens.Typography.fsSM,
                focused: $searchFocused,
                onEscape: { docs.clearSearch() },
                onMove: { docs.moveSelection($0) },
                onSubmit: { openResult(nil) }
            )
            if !text.wrappedValue.isEmpty {
                Button {
                    docs.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(height: DesignTokens.Spacing.sp6)
        .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
        )
        .help("Search Docs (⌘F)")
    }

    private func openResult(_ position: Int?) {
        guard let route = docs.openResult(at: position) else { return }
        model.showDocs(route)
    }

    // MARK: Tree

    private var tree: some View {
        ForEach(docs.sections) { section in
            let collapsed = docs.collapsedSections.contains(section.name)
            Button {
                docs.toggleSection(section.name)
            } label: {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Image(systemName: "chevron.right")
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                        .rotationEffect(collapsed ? .zero : .degrees(90))
                        .accessibilityHidden(true)
                    Text(section.name)
                    Spacer(minLength: DesignTokens.Spacing.sp1)
                    Text("\(section.pages.count)")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.horizontal, DesignTokens.Spacing.sp1)
                .frame(height: DesignTokens.Metrics.denseControlHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, DesignTokens.Spacing.sp2)
            .accessibilityLabel("\(section.name), \(section.pages.count) pages")
            .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
            .accessibilityAddTraits(.isHeader)
            if !collapsed {
                ForEach(section.pages) { page in
                    pageRow(page)
                }
            }
        }
    }

    private func pageRow(_ page: DocPage) -> some View {
        let selected = page.id == docs.page?.id
        return Button {
            model.showDocs(DocRoute(pageID: page.id))
        } label: {
            Text(page.title)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, DesignTokens.Spacing.sp2 + DesignTokens.Spacing.sp3)
                .padding(.trailing, DesignTokens.Spacing.sp2)
                .frame(maxWidth: .infinity, minHeight: DesignTokens.Metrics.rowHeight, alignment: .leading)
                .background(
                    selected ? selectionFill : Color.clear,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(page.description)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The selected row's fill, as the main sidebar's (`accentSoft`).
    private var selectionFill: Color {
        DesignTokens.Colors.accentSoft(for: colorScheme)
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        let results = docs.results
        if results.isEmpty {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                Text("No pages match “\(docs.searchText.trimmingCharacters(in: .whitespaces))”.")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text("Try fewer words.")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .padding(.vertical, DesignTokens.Spacing.sp3)
            .padding(.horizontal, DesignTokens.Spacing.sp1)
            .accessibilityElement(children: .combine)
        } else {
            Text(results.count == 1 ? "1 page" : "\(results.count) pages")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.horizontal, DesignTokens.Spacing.sp1)
                .padding(.bottom, DesignTokens.Spacing.sp1)
                .accessibilityAddTraits(.updatesFrequently)
            ForEach(Array(results.enumerated()), id: \.offset) { position, result in
                resultRow(result, selected: position == docs.selectedResult) { openResult(position) }
                    .id(position)
            }
        }
    }

    private func resultRow(_ result: DocSearchResult, selected: Bool, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: DesignTokens.Metrics.hairline) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp1) {
                    Text(DocsSearchText.emphasised(result.title, query: docs.searchText))
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                    Text(result.section)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize()
                }
                if let heading = result.heading {
                    Text(heading)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                }
                Text(result.snippet)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .padding(.vertical, DesignTokens.Spacing.sp1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? selectionFill : Color.clear,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(
                        selected ? DesignTokens.Colors.accent : .clear,
                        lineWidth: DesignTokens.Metrics.hairline
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The search words in a result title, semibold (D-173).
enum DocsSearchText {
    static func emphasised(_ title: String, query: String) -> AttributedString {
        var result = AttributedString(title)
        let words = query.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        for word in words {
            var searchStart = result.startIndex
            while searchStart < result.endIndex,
                  let range = result[searchStart...].range(
                      of: word, options: [.caseInsensitive, .diacriticInsensitive]
                  )
            {
                result[range].inlinePresentationIntent = .stronglyEmphasized
                searchStart = range.upperBound
            }
        }
        return result
    }
}

#Preview("Docs section") {
    DocsSection(model: ShellPreview.model())
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height)
}
