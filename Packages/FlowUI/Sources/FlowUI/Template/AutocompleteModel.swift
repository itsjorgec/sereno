// AutocompleteModel — the reference autocomplete state machine (PRD §11.7, ADR 0004, DESIGN §8). UIKit-free:
// the editor feeds it the raw text and caret, and applies the `TemplateEdit`s it returns.

import FlowEngine
import Observation

/// One autocomplete row (DESIGN §8: path, sample value truncated, type badge).
public struct AutocompleteItem: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// A root: `trigger`, an upstream slug, or a built-in.
        case root
        /// An object member.
        case key
        /// An array element.
        case index
        /// Typed text below a declared `"any"` leaf.
        case typed
        /// A filter after `|`.
        case filter
    }

    /// What the row shows as its name: `trigger`, `value`, `[0]`, `round`.
    public var label: String
    /// Muted text after the name: the action name, `alias for …`, or a filter summary.
    public var detail: String?
    /// The right-hand column: the truncated sample value (≤ 40 characters), the declared type, or a filter's
    /// signature hint (`round: n`).
    public var valuePreview: String?
    /// The type badge: a JSON type name, or `declared shape` when the row comes from the fallback.
    public var typeBadge: String?
    /// Whether → or `.` can drill into the row.
    public var isDrillable: Bool
    /// Whether the row comes from a declared output shape rather than a run (DESIGN §8).
    public var isDeclared: Bool
    /// The source text the row adds to the path (`trigger`, `.value`, `[0]`, `["content-type"]`) or, for a
    /// filter, its insertion (`round`, `default: `).
    public var step: String
    public var kind: Kind
    /// For a filter row, the signature's minimum argument count.
    public var requiredArguments: Int

    public var id: String {
        "\(kind):\(step)"
    }

    public init(
        label: String,
        detail: String? = nil,
        valuePreview: String? = nil,
        typeBadge: String? = nil,
        isDrillable: Bool = false,
        isDeclared: Bool = false,
        step: String,
        kind: Kind,
        requiredArguments: Int = 0
    ) {
        self.label = label
        self.detail = detail
        self.valuePreview = valuePreview
        self.typeBadge = typeBadge
        self.isDrillable = isDrillable
        self.isDeclared = isDeclared
        self.step = step
        self.kind = kind
        self.requiredArguments = requiredArguments
    }
}

/// The DESIGN §8 autocomplete: opens inside `{{`, lists roots, drills into samples or declared shapes, lists
/// filters after `|`, and turns a choice into a ``TemplateEdit``.
@MainActor
@Observable
public final class AutocompleteModel {
    public enum Mode: Sendable, Hashable {
        case path
        case filter
    }

    /// The badge of a row that comes from a declared shape (DESIGN §8).
    public static let declaredBadge = "declared shape"
    /// The empty state (DESIGN §8).
    public static let noMatches = "No matches"
    /// The empty state below a declared `"any"` leaf with nothing typed yet.
    public static let anyPathHint = "Any sub-path — type a key"
    /// The most array elements listed.
    public static let maxIndexes = 100

    /// Samples, declared shapes and root order.
    public var context: TemplateContext
    public private(set) var isOpen = false
    public private(set) var mode = Mode.path
    /// The path the rows extend; `nil` at the root level.
    public private(set) var base: TemplatePath?
    /// The text typed after the base (the fuzzy query).
    public private(set) var term = ""
    public private(set) var items: [AutocompleteItem] = []
    public private(set) var selectedIndex = 0
    /// Whether the rows below ``base`` come from a declared shape (the "declared shape" label row).
    public private(set) var isShowingDeclaredShape = false
    /// What to show when ``items`` is empty.
    public private(set) var emptyMessage = AutocompleteModel.noMatches

    @ObservationIgnored private var text = ""
    @ObservationIgnored private var caret = 0
    /// The raw offset of the `{{` being completed.
    @ObservationIgnored private var regionStart = 0
    /// The raw offset where the replaced token starts (the path, or the text after `|`).
    @ObservationIgnored private var tokenStart = 0

    public init(context: TemplateContext = .empty) {
        self.context = context
    }

    /// The group header (mockup 02): the base path, "Filters", or the root-level title.
    public var headerTitle: String {
        switch mode {
        case .filter: "Filters"
        case .path: base?.text ?? "Context — upstream first"
        }
    }

    /// The selected row, if any.
    public var selectedItem: AutocompleteItem? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    // MARK: - Input

    /// Recomputes the state for `text` with the caret at raw UTF-16 offset `caret`: open inside an unclosed
    /// `{{` on a path or after `|`, closed otherwise.
    public func update(text: String, caret: Int) {
        self.text = text
        self.caret = caret
        let units = Array(text.utf16)
        guard let open = TemplateRegion.openDelimiter(in: units, caret: caret) else {
            close()
            return
        }
        regionStart = open
        let inner = Array(units[(open + 2) ..< caret])
        if let pipe = Self.filterPipe(in: inner) {
            updateFilters(inner: inner, pipe: pipe, open: open)
        } else {
            updatePath(inner: inner)
        }
    }

    /// Closes the popover (⎋, caret left the region).
    public func close() {
        isOpen = false
        items = []
        base = nil
        term = ""
        selectedIndex = 0
        isShowingDeclaredShape = false
        emptyMessage = Self.noMatches
    }

    /// ↑ / ↓: moves the selection, wrapping.
    public func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = ((selectedIndex + delta) % items.count + items.count) % items.count
    }

    /// Hover: selects the row at `index`.
    public func select(index: Int) {
        guard items.indices.contains(index) else { return }
        selectedIndex = index
    }

    // MARK: - Commands

    /// ↩ / ⇥: inserts the selected row (`{{ path }}`, closing braces only if missing) and closes.
    public func accept() -> TemplateEdit? {
        accept(at: selectedIndex)
    }

    /// Click: inserts the row at `index` and closes.
    public func accept(at index: Int) -> TemplateEdit? {
        guard isOpen, items.indices.contains(index) else { return nil }
        let item = items[index]
        let edit: TemplateEdit = switch mode {
        case .path:
            replacingToken(with: (base?.text ?? "") + item.step, closing: .close)
        case .filter:
            replacingFilter(with: item)
        }
        close()
        return edit
    }

    /// → or `.`: drills into the selected row (writes `path.`) and lists its children.
    public func drillIn() -> TemplateEdit? {
        guard isOpen, mode == .path, let item = selectedItem, item.isDrillable else { return nil }
        let edit = replacingToken(with: (base?.text ?? "") + item.step + ".", closing: .none)
        update(text: edit.applied(to: text), caret: edit.caret)
        return edit
    }

    /// ←: back to the parent level; `nil` at the root level (the caret moves normally).
    public func back() -> TemplateEdit? {
        guard isOpen, mode == .path, let base else { return nil }
        let parent: String = if base.keys.isEmpty {
            ""
        } else {
            TemplatePath(root: base.root, keys: Array(base.keys.dropLast())).text + "."
        }
        let edit = replacingToken(with: parent, closing: .none)
        update(text: edit.applied(to: text), caret: edit.caret)
        return edit
    }

    /// `.` typed while open: drills into the selected row when it is drillable and matches what is typed;
    /// `nil` lets the `.` be typed.
    public func handleDot() -> TemplateEdit? {
        guard isOpen, mode == .path, let item = selectedItem, item.isDrillable else { return nil }
        guard term.isEmpty || FuzzyMatch.score(term, item.label) != nil else { return nil }
        return drillIn()
    }

    // MARK: - Path mode

    private func updatePath(inner: [UInt16]) {
        let tokenLength = Self.pathTokenLength(inner)
        let token = Array(inner[(inner.count - tokenLength)...])
        tokenStart = caret - tokenLength
        if let first = token.first, let scalar = Unicode.Scalar(first), ("0" ... "9").contains(scalar) {
            close()
            return
        }
        let cut = token.lastIndex { $0 == Self.dot || $0 == Self.leftBracket }
        var baseText = ""
        if let cut {
            baseText = String(decoding: token[..<cut], as: UTF16.self)
            let after = token[cut...]
            term = String(decoding: after.first == Self.dot ? after.dropFirst() : after, as: UTF16.self)
        } else {
            term = String(decoding: token, as: UTF16.self)
        }
        mode = .path
        isOpen = true
        if baseText.isEmpty, cut == nil {
            base = nil
            isShowingDeclaredShape = false
            emptyMessage = Self.noMatches
            setItems(rootItems())
        } else if let parsed = TemplatePath.parse(baseText) {
            base = parsed
            setItems(childItems(of: parsed))
        } else {
            base = nil
            isShowingDeclaredShape = false
            emptyMessage = Self.noMatches
            setItems([])
        }
    }

    private func setItems(_ pool: [AutocompleteItem]) {
        items = FuzzyMatch.rank(pool, by: term) { $0.label }
        selectedIndex = 0
    }

    private func rootItems() -> [AutocompleteItem] {
        var seen: Set<String> = []
        return context.rootOrder.filter { seen.insert($0).inserted }.map { root in
            let resolved = context.resolve(TemplatePath(root: root))
            var item = row(label: root, step: root, kind: .root, value: resolved.value, declared: resolved.isDeclared)
            item.detail = rootDetail(root)
            return item
        }
    }

    private func rootDetail(_ root: String) -> String? {
        switch root {
        case "trigger": context.triggerSlug.map { "alias for \($0)" }
        case "flow": "this Flow"
        case "now": "current time"
        case "env": "timezone, sunrise, sunset"
        case "credentials": "Keychain, opaque"
        default: context.actionNames[root]
        }
    }

    private func childItems(of path: TemplatePath) -> [AutocompleteItem] {
        let resolved = context.resolve(path)
        isShowingDeclaredShape = resolved.isDeclared
        emptyMessage = Self.noMatches
        let declared = resolved.isDeclared
        switch resolved.value {
        case let .object(members):
            return members.keys.sorted().map { key in
                row(label: key, step: TemplatePath.step(.key(key)), kind: .key, value: members[key], declared: declared)
            }
        case let .array(elements) where declared && elements.count == 1:
            var item = row(label: "[0]", step: "[0]", kind: .index, value: elements[0], declared: true)
            item.detail = "any index"
            return [item]
        case let .array(elements):
            return elements.prefix(Self.maxIndexes).enumerated().map { index, element in
                row(label: "[\(index)]", step: "[\(index)]", kind: .index, value: element, declared: declared)
            }
        case .string(TemplateContext.anyLeaf) where declared:
            return typedItems()
        default:
            return []
        }
    }

    /// Below a declared `"any"` leaf the typed text becomes the row (DESIGN §8 "a shape of `any` admits any
    /// sub-path").
    private func typedItems() -> [AutocompleteItem] {
        if term.isEmpty {
            emptyMessage = Self.anyPathHint
            return []
        }
        let step: String
        if term.hasPrefix("[") {
            let digits = term.dropFirst().filter { $0 != "]" }
            guard let index = Int(digits) else { return [] }
            step = "[\(index)]"
        } else {
            step = TemplatePath.step(.key(term))
        }
        return [AutocompleteItem(
            label: term,
            valuePreview: TemplateContext.anyLeaf,
            typeBadge: Self.declaredBadge,
            isDrillable: true,
            isDeclared: true,
            step: step,
            kind: .typed
        )]
    }

    private func row(
        label: String,
        step: String,
        kind: AutocompleteItem.Kind,
        value: JSONValue?,
        declared: Bool
    ) -> AutocompleteItem {
        let value = value ?? .null
        let isCredential = base?.root == "credentials"
        let preview: String = if isCredential {
            TemplateContext.credentialPlaceholder
        } else if declared {
            PillSegmenter.declaredTypeName(value)
        } else {
            TemplateValueText.preview(value)
        }
        let drillable = switch value {
        case let .object(members): !members.isEmpty
        case let .array(elements): !elements.isEmpty
        case .string(TemplateContext.anyLeaf): declared
        default: false
        }
        return AutocompleteItem(
            label: label,
            valuePreview: preview,
            typeBadge: declared ? Self.declaredBadge : value.typeName,
            isDrillable: drillable,
            isDeclared: declared,
            step: step,
            kind: kind
        )
    }

    // MARK: - Filter mode

    private func updateFilters(inner: [UInt16], pipe: Int, open: Int) {
        let head = String(decoding: inner[..<pipe], as: UTF16.self)
        let tail = String(decoding: inner[(pipe + 1)...], as: UTF16.self)
        let typed = String(tail.drop { $0 == " " || $0 == "\t" })
        guard !head.trimmingWhitespace().isEmpty,
              typed.isEmpty || typed.unicodeScalars.allSatisfy(TemplatePath.isIdentifierPart)
        else {
            close()
            return
        }
        mode = .filter
        isOpen = true
        base = nil
        term = typed
        isShowingDeclaredShape = false
        emptyMessage = Self.noMatches
        tokenStart = open + 2 + pipe + 1
        setItems(Template.filterSignatures.map { signature in
            AutocompleteItem(
                label: signature.name,
                detail: signature.summary,
                valuePreview: Self.hint(for: signature),
                step: signature.insertion,
                kind: .filter,
                requiredArguments: signature.arity.lowerBound
            )
        })
    }

    /// The signature hint (DESIGN §8 "filters with signatures"): `upper`, `default: arg`, `round[: arg]`.
    static func hint(for signature: FilterSignature) -> String {
        switch (signature.arity.lowerBound, signature.arity.upperBound) {
        case (_, 0): signature.name
        case (0, _): "\(signature.name)[: arg]"
        default: "\(signature.name): arg"
        }
    }

    private func replacingFilter(with item: AutocompleteItem) -> TemplateEdit {
        let insertion = " " + item.step
        let units = Array(text.utf16)
        if item.requiredArguments == 0 {
            return closingEdit(start: tokenStart, body: insertion, units: units)
        }
        // An argument follows: add the missing `}}` after the caret, but leave the caret before it.
        let edit = closingEdit(start: tokenStart, body: insertion, units: units)
        return TemplateEdit(range: edit.range, replacement: edit.replacement, caret: tokenStart + insertion.utf16.count)
    }

    // MARK: - Edits

    private enum Closing {
        case close
        case none
    }

    /// Replaces the path token (normalising `{{ ` when the token opens the expression) with `path`.
    private func replacingToken(with path: String, closing: Closing) -> TemplateEdit {
        let units = Array(text.utf16)
        let lead = units[(regionStart + 2) ..< tokenStart]
        let opensExpression = lead.allSatisfy { $0 == Self.space || $0 == Self.tab }
        let start = opensExpression ? regionStart : tokenStart
        let body = (opensExpression ? "{{ " : "") + path
        switch closing {
        case .none:
            return TemplateEdit(
                range: SourceRange(start: start, end: caret),
                replacement: body,
                caret: start + body.utf16.count
            )
        case .close:
            return closingEdit(start: start, body: body, units: units)
        }
    }

    /// Replaces `start..<caret` with `body`, then closes the expression: an immediate `}}` is normalised to
    /// ` }}` and stepped over; a later `}}` (before any `{{`) is left alone; otherwise ` }}` is added.
    private func closingEdit(start: Int, body: String, units: [UInt16]) -> TemplateEdit {
        var index = caret
        while index < units.count, units[index] == Self.space || units[index] == Self.tab {
            index += 1
        }
        if index + 1 < units.count, units[index] == Self.rightBrace, units[index + 1] == Self.rightBrace {
            let replacement = body + " }}"
            return TemplateEdit(
                range: SourceRange(start: start, end: index + 2),
                replacement: replacement,
                caret: start + replacement.utf16.count
            )
        }
        if Self.hasLaterClose(units, from: caret) {
            return TemplateEdit(
                range: SourceRange(start: start, end: caret),
                replacement: body,
                caret: start + body.utf16.count
            )
        }
        let replacement = body + " }}"
        return TemplateEdit(
            range: SourceRange(start: start, end: caret),
            replacement: replacement,
            caret: start + replacement.utf16.count
        )
    }

    // MARK: - Scanning

    private static let space = " ".utf16.first ?? 0
    private static let tab = "\t".utf16.first ?? 0
    private static let dot = ".".utf16.first ?? 0
    private static let pipe = "|".utf16.first ?? 0
    private static let leftBracket = "[".utf16.first ?? 0
    private static let rightBrace = "}".utf16.first ?? 0
    private static let leftBrace = "{".utf16.first ?? 0

    /// Whether a `}}` follows `offset` before the next `{{`.
    private static func hasLaterClose(_ units: [UInt16], from offset: Int) -> Bool {
        var index = offset
        while index + 1 < units.count {
            if units[index] == rightBrace, units[index + 1] == rightBrace {
                return true
            }
            if units[index] == leftBrace, units[index + 1] == leftBrace {
                return false
            }
            index += 1
        }
        return false
    }

    /// The offset of the last single `|` (not part of `||`) in `inner`.
    static func filterPipe(in inner: [UInt16]) -> Int? {
        var index = inner.count - 1
        while index >= 0 {
            if inner[index] == pipe {
                let before = index > 0 && inner[index - 1] == pipe
                let after = index + 1 < inner.count && inner[index + 1] == pipe
                if !before, !after {
                    return index
                }
                index -= before ? 2 : 1
                continue
            }
            index -= 1
        }
        return nil
    }

    /// The length of the path being typed at the end of `inner`: identifier characters, `.`, `[`, `]` and
    /// quotes.
    static func pathTokenLength(_ inner: [UInt16]) -> Int {
        var length = 0
        for unit in inner.reversed() {
            guard let scalar = Unicode.Scalar(unit), isPathCharacter(scalar) else { break }
            length += 1
        }
        return length
    }

    private static func isPathCharacter(_ scalar: Unicode.Scalar) -> Bool {
        TemplatePath.isIdentifierPart(scalar) || scalar == "." || scalar == "[" || scalar == "]" || scalar == "\""
            || scalar == "'"
    }
}
