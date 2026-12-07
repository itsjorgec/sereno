// GuideDocsParityTests — the Settings guides list the same steps as their Docs pages (onboarding PRD H10, ADR 0043
// §12): the D-147 "Show me how" guides against `approvals-setup.md` as DocsKit parses it (what the Docs section shows:
// each "## <guide title>" has an ordered list with one item per step, the same words), and the D-163 "How to write a
// script" guide against `run-command.md` (the same wrapper example, and each of its four steps' facts on the page).
// `ApprovalGuideCatalogTests` compares the approvals text byte for byte with its own reader; this one goes through
// the parser the app uses, so a page that renders differently from the Settings copy fails too.

import DocsKit
@testable import FlowUI
import Foundation
import Testing

struct GuideDocsParityTests {
    /// Markdown emphasis and code marks removed, whitespace collapsed: the words a reader sees.
    static func words(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// The lines the document's maintainer notes put under a step (`Open:`, `Copy:`, …); they are buttons in the
    /// pane, so the comparison stops at the first one.
    static let stepDataMarkers = [" Open: ", " Copy: ", " Save as credential: ", " Required", " Sereno: "]

    /// A step's words up to its first data line.
    static func stepText(_ text: String) -> String {
        var words = Self.words(text)
        for marker in stepDataMarkers {
            if let range = words.range(of: marker) {
                words = String(words[..<range.lowerBound])
            }
        }
        return words
    }

    /// The ordered list under the level-2 heading titled `title`, as each item's first paragraph.
    static func steps(under title: String, in page: DocPage) -> [String]? {
        guard let start = page.blocks.firstIndex(where: { block in
            if case let .heading(2, text, _) = block {
                return text.plainText == title
            }
            return false
        }) else { return nil }
        for block in page.blocks[(start + 1)...] {
            if case .heading(2, _, _) = block {
                return nil
            }
            if case let .list(true, _, items) = block {
                return items.map { item in
                    item.compactMap { child -> String? in
                        if case let .paragraph(inline) = child {
                            return inline.plainText
                        }
                        return nil
                    }.first ?? ""
                }
            }
        }
        return nil
    }

    @Test("each approval guide lists the same steps as approvals-setup.md")
    func approvalGuides() throws {
        let page = try #require(DocsTestSupport.library().page(id: "approvals-setup"))
        for guide in ApprovalGuides.all {
            let steps = try #require(Self.steps(under: guide.title, in: page), "no '## \(guide.title)' list")
            #expect(steps.count == guide.steps.count, "\(guide.slug): step count")
            for (index, pair) in zip(steps, guide.steps).enumerated() {
                let onPage = Self.stepText(pair.0)
                let inPane = Self.words(pair.1.text)
                #expect(onPage == inPane, "\(guide.slug) step \(index + 1)")
            }
        }
    }

    static func stepItems(under title: String, in page: DocPage) -> [[DocBlock]]? {
        guard let start = page.blocks.firstIndex(where: { block in
            if case let .heading(2, text, _) = block {
                return text.plainText == title
            }
            return false
        }) else { return nil }
        for block in page.blocks[(start + 1)...] {
            if case .heading(2, _, _) = block {
                return nil
            }
            if case let .list(true, _, items) = block {
                return items
            }
        }
        return nil
    }

    /// The Docs page draws each `Open:` / `Copy:` / `Save as credential:` / `Sereno:` / `Required` line as its own
    /// bullet under the step, and a note as its own paragraph, never run into the step text or a bullet.
    @Test("each approval step's data lines render as separate bullets on approvals-setup.md")
    func approvalStepDataLinesAreSeparate() throws {
        let page = try #require(DocsTestSupport.library().page(id: "approvals-setup"))
        let markers = GuideDocumentParser.markers + ["Required"]
        for guide in ApprovalGuides.all {
            let items = try #require(Self.stepItems(under: guide.title, in: page), "no '## \(guide.title)' list")
            for (index, pair) in zip(items, guide.steps).enumerated() {
                let (blocks, step) = pair
                let label = "\(guide.slug) step \(index + 1)"
                var bullets: [String] = []
                var notes: [String] = []
                for block in blocks.dropFirst() {
                    switch block {
                    case let .list(false, _, children):
                        for child in children {
                            guard case let .paragraph(inline)? = child.first else {
                                Issue.record("\(label): a bullet that is not text")
                                continue
                            }
                            bullets.append(inline.plainText)
                        }
                    case let .paragraph(inline):
                        notes.append(Self.words(inline.plainText))
                    default:
                        continue
                    }
                }
                let expected = step.opens.count + step.copies.count + (step.credential == nil ? 0 : 1)
                    + (step.fields.isEmpty ? 0 : 1) + (step.required ? 1 : 0)
                #expect(bullets.count == expected, "\(label): bullets \(bullets)")
                for bullet in bullets {
                    let hits = markers.filter { bullet.contains($0) }
                    #expect(hits.count == 1 && markers.contains(where: bullet.hasPrefix), "\(label): \(bullet)")
                    #expect(!bullet.contains("\n"), "\(label): a line ran into “\(bullet)”")
                }
                #expect(notes == step.notes.map(Self.words), "\(label): notes")
            }
        }
    }

    @Test("the script guide's wrapper is the page's example")
    func wrapperExample() throws {
        let page = try #require(DocsTestSupport.library().page(id: "run-command"))
        let code = page.blocks.flatMap(\.flattened).compactMap { block -> String? in
            if case let .code("zsh", _, text) = block {
                return text
            }
            return nil
        }.first
        #expect(code?.trimmingCharacters(in: .whitespacesAndNewlines) == CommandsGuideText.wrapperExample)
    }

    /// What each of the pane's four steps tells the reader, as the page words it.
    static let scriptStepFacts: [[String]] = [
        ["lowercase letters, digits and _, starting with a letter", "no extension", "ookla_speedtest"],
        ["small wrapper", "#!", "\"$@\""],
        ["/opt/homebrew/bin/speedtest", "which speedtest", "PATH"],
        ["chmod +x", "approve"],
    ]

    @Test("each step of the script guide is on run-command.md")
    func scriptGuideSteps() throws {
        let page = try #require(DocsTestSupport.library().page(id: "run-command"))
        let text = Self.words(page.markdown)
        #expect(CommandsGuideText.steps.count == Self.scriptStepFacts.count)
        for (index, facts) in Self.scriptStepFacts.enumerated() {
            for fact in facts {
                #expect(
                    Self.words(CommandsGuideText.steps[index]).contains(Self.words(fact))
                        || CommandsGuideText.steps[index].contains(fact),
                    "pane step \(index + 1) lacks “\(fact)”"
                )
                #expect(text.contains(Self.words(fact)), "run-command.md lacks “\(fact)” (pane step \(index + 1))")
            }
        }
    }
}
