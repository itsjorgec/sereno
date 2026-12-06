// DocInlineText — a page's inline runs as one selectable `Text` (D-176, ADR 0043 §6, §9): emphasis, strong, code
// and strikethrough; a link to another page or heading in `accent`, routed inside Docs; an `https` link in `accent`
// with the `arrow.up.right` symbol, opened by the system browser after a click; a repository file outside the docs
// root as plain text with "(in Sereno's source)"; any other link as plain text. Page links carry an in-process
// marker URL that only this view's `OpenURLAction` reads (no URL scheme is registered); no attribute from the
// document survives except those (ADR 0043 §9).

import DocsKit
import SwiftUI

/// The pure part: the display pieces of a `DocInline`, testable without a view.
enum DocInlineRendering {
    /// The marker scheme of a link that stays inside Docs. Never registered with the system and never opened: the
    /// paragraph's `OpenURLAction` takes it and returns `.handled`.
    static let internalScheme = "x-sereno-docs"
    static let sourceNote = " (in Sereno's source)"

    /// One piece of a paragraph: text (with its link, when any), or the external-link symbol after an `https` link.
    enum Piece: Equatable {
        case text(AttributedString)
        case externalMark
    }

    /// The pieces of `inline`, and the links an internal marker URL `x-sereno-docs:<n>` points into.
    static func pieces(_ inline: DocInline) -> (pieces: [Piece], links: [DocLink]) {
        var pieces: [Piece] = []
        var links: [DocLink] = []
        var current = AttributedString()
        func flush() {
            if !current.characters.isEmpty {
                pieces.append(.text(current))
                current = AttributedString()
            }
        }
        var index = 0
        let runs = inline.runs
        while index < runs.count {
            let run = runs[index]
            guard let link = run.link else {
                current += styled(run)
                index += 1
                continue
            }
            // Consecutive runs of one link ("**bold** text") stay one link.
            var end = index
            while end + 1 < runs.count, runs[end + 1].link == link {
                end += 1
            }
            var text = AttributedString()
            for part in runs[index ... end] {
                text += styled(part)
            }
            switch link.target {
            case .page, .anchor:
                links.append(link)
                text.link = URL(string: "\(internalScheme):\(links.count - 1)")
                text.foregroundColor = DesignTokens.Colors.accent
                current += text
            case let .external(url):
                text.link = url
                text.foregroundColor = DesignTokens.Colors.accent
                current += text
                flush()
                pieces.append(.externalMark)
            case .source:
                current += text
                var note = AttributedString(sourceNote)
                note.foregroundColor = DesignTokens.Colors.textSecondary
                current += note
            case .example:
                // The card follows the block (`DocBlockView`); the words stay in the sentence.
                text.foregroundColor = DesignTokens.Colors.accent
                current += text
            case .rejected:
                current += text
            }
            index = end + 1
        }
        flush()
        return (pieces, links)
    }

    /// A run's text with its Markdown emphasis; inline code in the mono face on `surfaceSunken` (D-177).
    static func styled(_ run: DocRun) -> AttributedString {
        var piece = AttributedString(run.text)
        var intent = InlinePresentationIntent()
        if run.style.contains(.emphasis) {
            intent.insert(.emphasized)
        }
        if run.style.contains(.strong) {
            intent.insert(.stronglyEmphasized)
        }
        if run.style.contains(.strikethrough) {
            intent.insert(.strikethrough)
        }
        if run.style.contains(.code) {
            intent.insert(.code)
            piece.backgroundColor = DesignTokens.Colors.surfaceSunken
        }
        if !intent.isEmpty {
            piece.inlinePresentationIntent = intent
        }
        return piece
    }

    /// The link a marker URL names, or nil for any other URL.
    static func internalLink(_ url: URL, in links: [DocLink]) -> DocLink? {
        guard url.scheme == internalScheme, let index = Int(url.absoluteString.dropFirst(internalScheme.count + 1)),
              links.indices.contains(index)
        else { return nil }
        return links[index]
    }

    /// The external addresses on the line, for the spoken hint ("opens in your browser", D-176).
    static func externalCount(_ inline: DocInline) -> Int {
        var seen: [DocLink] = []
        for run in inline.runs {
            if let link = run.link, case .external = link.target, seen.last != link {
                seen.append(link)
            }
        }
        return seen.count
    }

    /// The `json sereno-example` documents linked from this line by file (ADR 0043 §7), in order, once each.
    static func exampleNames(_ inline: DocInline) -> [String] {
        var names: [String] = []
        for run in inline.runs {
            if case let .example(name)? = run.link?.target, !names.contains(name) {
                names.append(name)
            }
        }
        return names
    }
}

/// Opens a link that stays inside Docs (a page or a heading). Set by `DocsSection`.
struct DocLinkHandler {
    let open: @MainActor (DocLinkTarget) -> Void
}

extension EnvironmentValues {
    @Entry var docLinkHandler = DocLinkHandler { _ in }
}

/// A paragraph, list item, table cell or heading's inline text.
struct DocInlineText: View {
    let inline: DocInline
    var font: Font = DesignTokens.Typography.body
    var color: Color = DesignTokens.Colors.textPrimary
    @Environment(\.docLinkHandler) private var handler

    var body: some View {
        let rendered = DocInlineRendering.pieces(inline)
        let links = rendered.links
        let externals = DocInlineRendering.externalCount(inline)
        return Self.text(rendered.pieces)
            .font(font)
            .foregroundStyle(color)
            .lineSpacing(DesignTokens.Typography.fsMD * (DesignTokens.Typography.lineHeightNormal - 1))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .environment(\.openURL, OpenURLAction { url in
                if let link = DocInlineRendering.internalLink(url, in: links) {
                    handler.open(link.target)
                    return .handled
                }
                // Only `https` ever carries a link here (`DocInlineRendering.pieces`); it opens in the browser.
                return url.scheme == "https" ? .systemAction : .discarded
            })
            .accessibilityHint(externals > 0 ? "Links on this line open in your browser" : "")
    }

    /// One `Text` of the pieces; the external mark is the `arrow.up.right` symbol (D-176).
    static func text(_ pieces: [DocInlineRendering.Piece]) -> Text {
        var result = Text(verbatim: "")
        for piece in pieces {
            switch piece {
            case let .text(attributed):
                result = Text("\(result)\(Text(attributed))")
            case .externalMark:
                result = Text("\(result)\(Image(systemName: "arrow.up.right"))")
            }
        }
        return result
    }
}

#Preview("Inline text") {
    let page = DocPage(path: "preview.md", source: """
    Plain, *emphasis*, **strong**, `code`, a [page link](actions/delay.md), an \
    [address](https://example.com/docs) and [an ADR](../adr/0042-run-command.md).
    """)
    let inline: DocInline = if case let .paragraph(inline)? = page.blocks.first {
        inline
    } else {
        DocInline(plain: "")
    }
    return ControlPreviewPair {
        DocInlineText(inline: inline)
            .padding(DesignTokens.Spacing.sp4)
    }
}
