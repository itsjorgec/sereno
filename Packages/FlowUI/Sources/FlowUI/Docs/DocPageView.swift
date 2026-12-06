// DocPageView — the reading column (D-177): at most `docs.readingW` wide, centred, `sp6` side padding; the section
// name, the page title in `fs.xl` semibold (the page's H1, never shown twice), the description, the blocks in one
// lazy stack, and the footer naming the app version. A link or Learn more scrolls its heading to the top and tints
// it for 1 s, then fades over `t.slow` (Reduce Motion: 2 s, no fade; D-174). VoiceOver focus lands on the title after
// a page change and on the heading after a Learn more (ADR 0043 §11). The not-found page links to Start here.

import DocsKit
import SwiftUI

struct DocPageView: View {
    let docs: DocsModel
    let onOpenExample: (String) -> Void
    let onStartHere: () -> Void

    @AccessibilityFocusState private var focus: String?
    @State private var tinted: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let titleFocus = "title"

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                    if let page = docs.page {
                        content(page)
                    } else if docs.phase == .loading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, DesignTokens.Metrics.Docs.notFoundTopInset)
                    } else {
                        notFound
                    }
                    footer
                }
                .padding(.horizontal, DesignTokens.Spacing.sp6)
                .padding(.top, DesignTokens.Spacing.sp6)
                .padding(.bottom, DesignTokens.Spacing.sp8)
                .frame(maxWidth: DesignTokens.Metrics.Docs.readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .id(Self.top)
            }
            .background(DesignTokens.Colors.surface)
            .onChange(of: docs.pageID, initial: true) { _, _ in
                scroller.scrollTo(Self.top, anchor: .top)
                if docs.highlight == nil {
                    focus = Self.titleFocus
                }
            }
            .task(id: TargetKey(page: docs.page?.id, highlight: docs.highlight)) {
                await follow(docs.highlight, scroller)
            }
        }
    }

    private static let top = "docs.top"

    private struct TargetKey: Equatable {
        let page: String?
        let highlight: DocHighlight?
    }

    /// Scrolls to the asked heading once the page shows, tints it, then lets it go (D-174).
    private func follow(_ highlight: DocHighlight?, _ scroller: ScrollViewProxy) async {
        guard let highlight, let page = docs.page else { return }
        guard page.anchors.contains(where: { $0.anchor == highlight.anchor }) else {
            // A target missing in this version opens the page's top (D-174).
            docs.clearHighlight(highlight)
            return
        }
        // One turn so the lazy stack has the page's blocks before scrolling.
        await Task.yield()
        scroller.scrollTo(highlight.anchor, anchor: .top)
        tinted = highlight.anchor
        focus = highlight.anchor
        let hold = reduceMotion ? DesignTokens.Motion.docsHighlightHoldReduced : DesignTokens.Motion.docsHighlightHold
        try? await Task.sleep(for: hold)
        guard !Task.isCancelled else { return }
        tinted = nil
        docs.clearHighlight(highlight)
    }

    @ViewBuilder
    private func content(_ page: DocPage) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(page.section)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(page.title)
                .font(DesignTokens.Typography.flowTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHeading(.h1)
                .accessibilityFocused($focus, equals: Self.titleFocus)
            if !page.description.isEmpty {
                Text(page.description)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.bottom, DesignTokens.Spacing.sp2)
        let context = DocBlockContext(
            imageURL: { docs.imageURL(for: $0) },
            exampleText: { docs.exampleText(name: $0) },
            openExample: onOpenExample,
            highlightedAnchor: tinted
        )
        LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            ForEach(Array(Self.bodyBlocks(page).enumerated()), id: \.offset) { offset, block in
                DocBlockView(block: block, context: context)
                    .id(Self.anchor(of: block) ?? "docs.block.\(offset)")
                    .accessibilityFocused($focus, equals: Self.anchor(of: block) ?? "")
            }
        }
    }

    /// The blocks under the title: the page's first H1 is the title, so it is not drawn twice (D-177).
    static func bodyBlocks(_ page: DocPage) -> [DocBlock] {
        var blocks = page.blocks
        let first = blocks.firstIndex { block in
            if case let .heading(1, text, _) = block {
                return text.plainText == page.title
            }
            return false
        }
        if let first {
            blocks.remove(at: first)
        }
        return blocks
    }

    static func anchor(of block: DocBlock) -> String? {
        if case let .heading(_, _, anchor) = block {
            return anchor
        }
        return nil
    }

    private var notFound: some View {
        VStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: "doc.questionmark")
                .font(DesignTokens.Typography.ui(DesignTokens.Metrics.Docs.notFoundSymbol))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(Self.notFoundTitle)
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityFocused($focus, equals: Self.titleFocus)
            Text("The link asked for “\(docs.pageID)”.")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            TextButton("Go to Start here", density: .regular, action: onStartHere)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, DesignTokens.Metrics.Docs.notFoundTopInset)
    }

    static let notFoundTitle = "This page isn't in this version of Sereno."

    private var footer: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            ShellHairline()
            Text(Self.footer(version: docs.source.appVersion))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .padding(.top, DesignTokens.Spacing.sp8)
    }

    /// "Sereno 1.2 (40) · These pages match this version." (D-177, ADR 0043 §2).
    static func footer(version: String) -> String {
        let name = version.isEmpty ? "Sereno" : "Sereno \(version)"
        return "\(name) · These pages match this version."
    }
}
