// DocBlockView — one `DocBlock` drawn with DesignTokens only (D-177, ADR 0043 §4): headings with the header trait,
// paragraphs at `fs.md` / `lh.normal`, lists with hanging indents (ordered lists keep their numbers), block quotes with
// a 3 pt `border` bar, GitHub alerts as `*Soft` callouts that start with their kind, code blocks in the mono face on
// `surfaceSunken` with Copy, tables as a hairline grid that scrolls sideways, images from the bundle only, rules, and
// example cards (D-178). Nested blocks recurse through `DocBlockView`.

import DocsKit
import ImageIO
import SwiftUI

/// What a block view needs from the section: files, actions and the heading to tint.
struct DocBlockContext {
    var imageURL: (DocImageSource) -> URL? = { _ in nil }
    var exampleText: (String) -> String? = { _ in nil }
    var openExample: (String) -> Void = { _ in }
    var highlightedAnchor: String?
}

struct DocBlockView: View {
    let block: DocBlock
    let context: DocBlockContext

    var body: some View {
        switch block {
        case let .heading(level, text, anchor):
            DocHeadingView(level: level, text: text, isHighlighted: context.highlightedAnchor == anchor)
        case let .paragraph(inline):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                DocInlineText(inline: inline)
                linkedExamples(inline)
            }
        case let .list(ordered, start, items):
            listView(ordered: ordered, start: start, items: items)
        case let .quote(blocks):
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sp3) {
                Rectangle()
                    .fill(DesignTokens.Colors.border)
                    .frame(width: DesignTokens.Metrics.Docs.quoteBar)
                    .accessibilityHidden(true)
                nested(blocks)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case let .callout(kind, blocks):
            DocCalloutView(kind: kind, blocks: blocks, context: context)
        case let .code(language, _, text):
            DocCodeBlock(text: text, language: language)
        case let .example(json):
            DocExampleCard(json: json, onOpen: context.openExample)
        case let .table(header, rows, alignments):
            DocTableView(header: header, rows: rows, alignments: alignments)
        case let .image(source, alt):
            DocImageView(url: context.imageURL(source), alt: alt)
        case .rule:
            ShellHairline()
                .padding(.vertical, DesignTokens.Spacing.sp3)
        }
    }

    /// Blocks inside a list item, quote or callout, `sp3` apart like the page's.
    private func nested(_ blocks: [DocBlock]) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, child in
                DocBlockView(block: child, context: context)
            }
        }
    }

    /// Cards for the skill examples a line links to by file (ADR 0043 §7).
    private func linkedExamples(_ inline: DocInline) -> some View {
        ForEach(DocInlineRendering.exampleNames(inline), id: \.self) { name in
            if let json = context.exampleText(name) {
                DocExampleCard(json: json, onOpen: context.openExample)
            }
        }
    }

    private func listView(ordered: Bool, start: Int, items: [[DocBlock]]) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            ForEach(Array(items.enumerated()), id: \.offset) { offset, item in
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                    Text(ordered ? "\(start + offset)." : "•")
                        .font(DesignTokens.Typography.body)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .frame(minWidth: DesignTokens.Spacing.sp4, alignment: .trailing)
                        .accessibilityHidden(!ordered)
                    nested(item)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.leading, DesignTokens.Spacing.sp2)
    }
}

/// A heading: H1 `fs.xl`, H2 `fs.lg`, H3 `fs.md` semibold, H4 and lower `fs.md` medium (D-177); the D-174 tint when a
/// link or Learn more asked for it.
struct DocHeadingView: View {
    let level: Int
    let text: DocInline
    let isHighlighted: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DocInlineText(inline: text, font: Self.font(level: level))
            .padding(.top, level <= 2 ? DesignTokens.Spacing.sp3 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHighlighted ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear)
            .animation(
                reduceMotion ? nil : DesignTokens.Motion.animation(DesignTokens.Motion.slow, reduceMotion: false),
                value: isHighlighted
            )
            .accessibilityAddTraits(.isHeader)
            .accessibilityHeading(Self.accessibilityLevel(level))
    }

    static func font(level: Int) -> Font {
        switch level {
        case 1: DesignTokens.Typography.ui(DesignTokens.Typography.fsXL, weight: DesignTokens.Typography.weightSemibold)
        case 2: DesignTokens.Typography.ui(DesignTokens.Typography.fsLG, weight: DesignTokens.Typography.weightSemibold)
        case 3: DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold)
        default: DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightMedium)
        }
    }

    static func accessibilityLevel(_ level: Int) -> AccessibilityHeadingLevel {
        switch level {
        case 1: .h1
        case 2: .h2
        case 3: .h3
        case 4: .h4
        case 5: .h5
        default: .h6
        }
    }
}

/// A GitHub alert (D-177): the kind's `*Soft` fill, its symbol, and its word in semibold before the text.
struct DocCalloutView: View {
    let kind: DocCalloutKind
    let blocks: [DocBlock]
    let context: DocBlockContext
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: Self.symbol(kind))
                .foregroundStyle(Self.tint(kind))
                .frame(width: DesignTokens.Metrics.Docs.calloutSymbolColumn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                Text(kind.title + ".")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(Self.tint(kind))
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, child in
                    DocBlockView(block: child, context: context)
                }
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.fill(kind, colorScheme), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.title):")
    }

    static func symbol(_ kind: DocCalloutKind) -> String {
        switch kind {
        case .note: "info.circle"
        case .tip: "lightbulb"
        case .important: "exclamationmark.bubble"
        case .warning: "exclamationmark.triangle"
        case .caution: "octagon"
        }
    }

    static func tint(_ kind: DocCalloutKind) -> Color {
        switch kind {
        case .note: DesignTokens.Colors.info
        case .tip: DesignTokens.Colors.success
        case .important: DesignTokens.Colors.accent
        case .warning: DesignTokens.Colors.warning
        case .caution: DesignTokens.Colors.danger
        }
    }

    static func fill(_ kind: DocCalloutKind, _ scheme: ColorScheme) -> Color {
        switch kind {
        case .note: DesignTokens.Colors.infoSoft
        case .tip: DesignTokens.Colors.successSoft
        case .important: DesignTokens.Colors.accentSoft(for: scheme)
        case .warning: DesignTokens.Colors.warningSoft
        case .caution: DesignTokens.Colors.dangerSoft
        }
    }
}

/// A code block (D-177): mono `fs.sm` on `surfaceSunken`, `r.panel`, `sp3` padding, sideways scroll, Copy (D-129) at
/// the top right. One accessibility element, "Code, N lines", with Copy as its action (ADR 0043 §11).
struct DocCodeBlock: View {
    let text: String
    let language: String?

    var body: some View {
        let lines = text.components(separatedBy: "\n").count
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal) {
                Text(language == "json" ? DocJSONHighlighter.highlight(text) : AttributedString(text))
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(DesignTokens.Spacing.sp3)
                    .padding(.trailing, DesignTokens.Spacing.sp8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton("Copy") { CopyJSON.copyToPasteboard(text) }
                .padding(DesignTokens.Spacing.sp1)
        }
        .background(DesignTokens.Colors.surfaceSunken, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Code, \(lines) \(lines == 1 ? "line" : "lines")")
        .accessibilityAction(named: "Copy") { CopyJSON.copyToPasteboard(text) }
    }
}

/// A table (D-177): `border` hairlines, the header row semibold on `surfaceSunken`, columns aligned as written,
/// sideways scroll when wider than the column. VoiceOver reads it row by row with the headers.
struct DocTableView: View {
    let header: [DocInline]
    let rows: [[DocInline]]
    let alignments: [DocTableAlignment]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { column, cell in
                        self.cell(cell, column: column, isHeader: true)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                            self.cell(cell, column: column, isHeader: false)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(spoken(row))
                }
            }
            .overlay(Rectangle().strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ inline: DocInline, column: Int, isHeader: Bool) -> some View {
        let alignment = alignments.indices.contains(column) ? alignments[column] : .none
        return DocInlineText(
            inline: inline,
            font: isHeader
                ? DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                )
                : DesignTokens.Typography.body
        )
        .multilineTextAlignment(Self.textAlignment(alignment))
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .padding(.vertical, DesignTokens.Spacing.sp1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.frameAlignment(alignment))
        .background(isHeader ? DesignTokens.Colors.surfaceSunken : .clear)
        .overlay(Rectangle().strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline / 2))
        .accessibilityAddTraits(isHeader ? .isHeader : [])
    }

    /// "Header: value, Header: value" for one row.
    private func spoken(_ row: [DocInline]) -> String {
        zip(header, row).map { "\($0.plainText): \($1.plainText)" }.joined(separator: ", ")
    }

    static func textAlignment(_ alignment: DocTableAlignment) -> TextAlignment {
        switch alignment {
        case .center: .center
        case .right: .trailing
        case .none, .left: .leading
        }
    }

    static func frameAlignment(_ alignment: DocTableAlignment) -> Alignment {
        switch alignment {
        case .center: .top
        case .right: .topTrailing
        case .none, .left: .topLeading
        }
    }
}

/// An image from the bundle only (ADR 0043 §9): a file `DocsLibrary.imageURL` returned (inside the root, not a
/// symlink, at most 5 MB) whose sides are at most 4,096 px, read with ImageIO; fits the column, never upscaled.
/// Anything
/// else shows its alt text in a `border` box with the `photo` symbol (D-176).
struct DocImageView: View {
    let url: URL?
    let alt: String
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let image = url.flatMap(Self.load) {
            Image(decorative: image, scale: displayScale)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: CGFloat(image.width) / displayScale)
                .accessibilityLabel(alt)
                .accessibilityAddTraits(.isImage)
        } else {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: "photo")
                    .accessibilityHidden(true)
                Text(alt)
                    .font(DesignTokens.Typography.subtitle)
            }
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .padding(DesignTokens.Spacing.sp3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                    .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel(alt)
            .accessibilityAddTraits(.isImage)
        }
    }

    /// The image, or nil when it is not PNG, JPEG or HEIC data or a side is over the limit (checked from the
    /// header, before decoding).
    static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              fitsLimit(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Whether the header's pixel size is within `imageMaxPixels` on each side.
    static func fitsLimit(_ properties: [CFString: Any]?) -> Bool {
        guard let width = properties?[kCGImagePropertyPixelWidth] as? Int,
              let height = properties?[kCGImagePropertyPixelHeight] as? Int
        else { return false }
        let limit = DesignTokens.Metrics.Docs.imageMaxPixels
        return width > 0 && height > 0 && width <= limit && height <= limit
    }
}

#Preview("Blocks") {
    let page = DocPage(path: "preview.md", source: """
    ## A heading

    A paragraph with `code`.

    1. First
    2. Second

    > [!WARNING]
    > Locks open for anyone at the door.

    | Code | Meaning |
    |---|:-:|
    | `a` | one |

    ```zsh
    echo hello
    ```

    ![A missing screenshot](images/none.png)
    """)
    return ScrollView {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in
                DocBlockView(block: block, context: DocBlockContext())
            }
        }
        .padding(DesignTokens.Spacing.sp6)
    }
    .frame(width: DesignTokens.Metrics.Docs.readingWidth)
}
