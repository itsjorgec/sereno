import Foundation

/// One block of a parsed page (ADR 0043 §4). The views draw these and never see Markdown.
public indirect enum DocBlock: Sendable, Hashable {
    /// A heading; `anchor` follows GitHub's heading-id rule, made unique within the page (``DocAnchor``).
    case heading(level: Int, text: DocInline, anchor: String)
    case paragraph(DocInline)
    /// A list; `start` is the first item's number (1 for an unordered list). Each item is a list of blocks.
    case list(ordered: Bool, start: Int, items: [[DocBlock]])
    case quote([DocBlock])
    /// A GitHub alert: a block quote whose first line is `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` or
    /// `[!CAUTION]`. The marker line is removed from `blocks`.
    case callout(kind: DocCalloutKind, blocks: [DocBlock])
    /// A fenced or indented code block. `language` is the first word of the info string, `flags` the rest.
    case code(language: String?, flags: [String], text: String)
    /// A fenced block whose info string is `json sereno-example`: a whole `sereno.flow` or `sereno.dashboard`
    /// document the app draws as an example card with Open in Sereno (ADR 0043 §7).
    case example(json: String)
    /// A table; every row has `header.count` cells (short rows are padded with empty cells).
    case table(header: [DocInline], rows: [[DocInline]], alignments: [DocTableAlignment])
    /// A paragraph that holds a single image and nothing else.
    case image(source: DocImageSource, alt: String)
    case rule
}

public enum DocCalloutKind: String, Sendable, Hashable, CaseIterable {
    case note = "NOTE"
    case tip = "TIP"
    case important = "IMPORTANT"
    case warning = "WARNING"
    case caution = "CAUTION"

    /// The word the renderer and VoiceOver start the callout with ("Warning").
    public var title: String {
        rawValue.prefix(1) + rawValue.dropFirst().lowercased()
    }
}

public enum DocTableAlignment: Sendable, Hashable {
    case none, left, center, right
}

/// Inline text: a sequence of styled runs.
public struct DocInline: Sendable, Hashable {
    public var runs: [DocRun]

    public init(_ runs: [DocRun] = []) {
        self.runs = runs
    }

    public init(plain text: String) {
        runs = text.isEmpty ? [] : [DocRun(text: text)]
    }

    /// The text with no styling; an image contributes its alt text.
    public var plainText: String {
        runs.map(\.text).joined()
    }

    public var isEmpty: Bool {
        plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Foundation's attributed form for a `Text` view: emphasis, strong, code and strikethrough as
    /// `inlinePresentationIntent`, `link` set only for `https` targets, and every link's ``DocLink`` under
    /// ``DocLinkAttribute`` so a view can route page links itself. No other attribute from the document survives.
    public var attributedString: AttributedString {
        var result = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            var intent = InlinePresentationIntent()
            if run.style.contains(.emphasis) {
                intent.insert(.emphasized)
            }
            if run.style.contains(.strong) {
                intent.insert(.stronglyEmphasized)
            }
            if run.style.contains(.code) {
                intent.insert(.code)
            }
            if run.style.contains(.strikethrough) {
                intent.insert(.strikethrough)
            }
            if !intent.isEmpty {
                piece.inlinePresentationIntent = intent
            }
            if let link = run.link {
                piece[DocLinkAttribute.self] = link
                if case let .external(url) = link.target {
                    piece.link = url
                }
            }
            result += piece
        }
        return result
    }
}

/// The ``DocLink`` of a run inside ``DocInline/attributedString``.
public enum DocLinkAttribute: AttributedStringKey {
    public typealias Value = DocLink
    public static let name = "sereno.docs.link"
}

public struct DocInlineStyle: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let emphasis = DocInlineStyle(rawValue: 1 << 0)
    public static let strong = DocInlineStyle(rawValue: 1 << 1)
    public static let code = DocInlineStyle(rawValue: 1 << 2)
    public static let strikethrough = DocInlineStyle(rawValue: 1 << 3)
}

/// A styled piece of inline text. When `image` is set the run is an inline image and `text` is its alt text.
public struct DocRun: Sendable, Hashable {
    public var text: String
    public var style: DocInlineStyle
    public var link: DocLink?
    public var image: DocImageSource?

    public init(text: String, style: DocInlineStyle = [], link: DocLink? = nil, image: DocImageSource? = nil) {
        self.text = text
        self.style = style
        self.link = link
        self.image = image
    }
}

/// A link as written, and what it points to.
public struct DocLink: Sendable, Hashable {
    /// The destination as the page wrote it.
    public var destination: String
    public var target: DocLinkTarget
    /// The visible text looked like an address on a different host, so DocsKit replaced it with the target
    /// (ADR 0043 §9: text cannot disguise where a link goes).
    public var disguised: Bool

    public init(destination: String, target: DocLinkTarget, disguised: Bool = false) {
        self.destination = destination
        self.target = target
        self.disguised = disguised
    }
}

/// Where a link goes (ADR 0043 §6, §9).
public enum DocLinkTarget: Sendable, Hashable {
    /// Another page, by the id its path gives (`actions/delay`); it may be an alias. Whether it exists is
    /// ``DocsLibrary/resolve(_:from:)``'s question.
    case page(id: String, anchor: String?)
    /// A heading of the same page (`#anchor`).
    case anchor(String)
    /// An `https` address with a host. Opens in the user's browser after a click.
    case external(URL)
    /// A file of the repository outside the docs root (an ADR, `DESIGN.md`), as a repository-relative path. Not
    /// bundled: rendered as plain text with "(in Sereno's source)".
    case source(path: String, anchor: String?)
    /// One of the sereno-flows skill's examples (`.claude/skills/sereno-flows/references/examples/<name>`), drawn
    /// as an example card from the bundled copy.
    case example(name: String)
    /// Anything else: rendered as plain text, and a drift-test failure.
    case rejected(DocLinkRejection)
}

public enum DocLinkRejection: Sendable, Hashable, CustomStringConvertible {
    case empty
    /// A scheme other than `https` (`http`, `file`, `javascript`, `data`, `mailto`, custom).
    case scheme(String)
    case unparseable
    /// A site-absolute path (`/docs/...`); write a relative one.
    case absolutePath
    /// A relative path inside the docs root that is not a `.md` page.
    case notAPage
    /// A relative path that climbs above the repository.
    case outsideRepository

    public var description: String {
        switch self {
        case .empty: "empty destination"
        case let .scheme(scheme): "scheme '\(scheme)' is not allowed (only https)"
        case .unparseable: "the address does not parse"
        case .absolutePath: "absolute paths are not allowed; write a relative link"
        case .notAPage: "a relative link inside the docs root must name a .md page"
        case .outsideRepository: "the path leaves the repository"
        }
    }
}

/// Where an image comes from. Only paths inside the docs root load (ADR 0043 §9).
public enum DocImageSource: Sendable, Hashable {
    /// A path relative to the docs root (`images/google-oauth/01-project-picker.png`).
    case bundled(path: String)
    /// Never loaded; the alt text renders instead.
    case rejected(destination: String, reason: DocImageRejection)
}

public enum DocImageRejection: Sendable, Hashable, CustomStringConvertible {
    /// A remote or other scheme address: never fetched.
    case remote
    case outsideRoot
    /// Not PNG, JPEG or HEIC.
    case unsupportedType
    case unparseable

    public var description: String {
        switch self {
        case .remote: "remote images are never fetched; put the file under docs/guides/images/"
        case .outsideRoot: "the image path leaves the docs root"
        case .unsupportedType: "only .png, .jpg, .jpeg and .heic images load"
        case .unparseable: "the image path does not parse"
        }
    }
}

// MARK: - Walking the tree

public extension DocBlock {
    /// The block and every block nested in it, depth first, in document order.
    var flattened: [DocBlock] {
        switch self {
        case let .list(_, _, items): [self] + items.flatMap { $0.flatMap(\.flattened) }
        case let .quote(blocks), let .callout(_, blocks): [self] + blocks.flatMap(\.flattened)
        default: [self]
        }
    }

    /// The inline texts this block holds directly (a heading's text, a paragraph, every table cell).
    var inlines: [DocInline] {
        switch self {
        case let .heading(_, text, _): [text]
        case let .paragraph(inline): [inline]
        case let .table(header, rows, _): header + rows.flatMap(\.self)
        default: []
        }
    }

    /// Plain text of the block and its children, one line per leaf block.
    var plainText: String {
        switch self {
        case let .heading(_, text, _), let .paragraph(text): text.plainText
        case let .list(_, _, items): items.map { $0.map(\.plainText).joined(separator: "\n") }.joined(separator: "\n")
        case let .quote(blocks), let .callout(_, blocks): blocks.map(\.plainText).joined(separator: "\n")
        case let .code(_, _, text): text
        case let .example(json): json
        case let .table(header, rows, _):
            ([header] + rows).map { $0.map(\.plainText).joined(separator: " | ") }.joined(separator: "\n")
        case let .image(_, alt): alt
        case .rule: ""
        }
    }
}
