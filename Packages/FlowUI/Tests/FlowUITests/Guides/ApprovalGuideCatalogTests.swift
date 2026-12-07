// ApprovalGuideCatalogTests — the guide catalog is `docs/guides/approvals-setup.md` as data (D-147): this parses the
// document by the rules in its "How to read this file" list and compares every guide, step, button and value with
// `ApprovalGuides`. Also the gating, the ticks' persistence and the `{host}` / `{port}` filling.

import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

struct ApprovalGuideCatalogTests {
    static func documentURL() -> URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 6 {
            url.deleteLastPathComponent()
        }
        return url.appending(path: "docs/guides/approvals-setup.md")
    }

    @Test func catalogMatchesTheDocument() throws {
        let text = try String(contentsOf: Self.documentURL(), encoding: .utf8)
        let parsed = try GuideDocumentParser.parse(text)
        #expect(parsed.map(\.slug) == ApprovalGuides.all.map(\.slug))
        for (document, catalog) in zip(parsed, ApprovalGuides.all) {
            #expect(document.title == catalog.title)
            #expect(document.preface == catalog.preface, "preface of \(catalog.slug)")
            #expect(document.closing == catalog.closing, "closing of \(catalog.slug)")
            #expect(document.steps.count == catalog.steps.count, "step count of \(catalog.slug)")
            for (index, pair) in zip(document.steps, catalog.steps).enumerated() {
                #expect(pair.0 == pair.1, "\(catalog.slug) step \(index + 1)")
            }
        }
    }

    @Test func fiveGuidesInTheMenuOrder() {
        #expect(ApprovalGuides.all.map(\.slug) == [
            "tailscale-funnel", "cloudflare-tunnel", "slack-approvals", "discord-approvals", "teams-approvals",
        ])
        #expect(ApprovalGuides.all.map(ApprovalChannelsPane.menuTitle) == [
            "Tailscale Funnel", "Cloudflare Tunnel", "Slack", "Discord", "Teams",
        ])
        #expect(ApprovalGuides.guide(for: .mac) == nil)
        #expect(ApprovalGuides.guide(for: .teams)?.slug == "teams-approvals")
    }

    @Test func asOfLine() {
        #expect(Guide.asOfLine == "As of November 2026. Wording on these sites changes; if a button reads slightly "
            + "differently, take the one that means the same.")
    }

    @Test func buttonTitles() throws {
        let manifest = try #require(ApprovalGuides.slackApprovals.steps[1].copies.first)
        #expect(manifest.isMultiline)
        #expect(manifest.buttonTitle == "Copy app manifest")
        let link = try #require(ApprovalGuides.slackApprovals.steps[0].opens.first)
        #expect(link.buttonTitle == "Open Your Apps")
        #expect(GuideField.channelID.buttonTitle == "Fill in Channel ID")
    }

    // MARK: Values

    @Test func valuesFromThePane() throws {
        let values = GuideValues(publicURL: "https://mac.example-tailnet.ts.net", port: 9001)
        let slack = try #require(ApprovalGuides.slackApprovals.steps[2].copies.first)
        #expect(values.fill(slack.value) == "https://mac.example-tailnet.ts.net/approvals/slack")
        let funnel = try #require(ApprovalGuides.tailscaleFunnel.steps[2].copies.first)
        #expect(values.fill(funnel.value)
            == "tailscale funnel --bg --https=443 --set-path=/approvals http://127.0.0.1:9001")
        let manifest = try #require(values.fill(ApprovalGuides.slackApprovals.steps[1].copies[0].value))
        #expect(manifest.contains("\"request_url\": \"https://mac.example-tailnet.ts.net/approvals/slack\""))
    }

    @Test func aValueThatNeedsTheHostWaitsForThePublicURL() throws {
        let values = GuideValues(publicURL: nil, port: 8645)
        let discord = try #require(ApprovalGuides.discordApprovals.steps[7].copies.first)
        #expect(discord.needsHost)
        #expect(values.fill(discord.value) == nil)
        #expect(GuideValues.missingHost == "Set a public URL first")
        let service = try #require(ApprovalGuides.cloudflareTunnel.steps[3].copies.last)
        #expect(values.fill(service.value) == "localhost:8645")
    }

    @Test func vendorURLsAgreeWithTheRuntime() {
        let publicURL = "https://mac.example-tailnet.ts.net:8443"
        let values = GuideValues(publicURL: publicURL, port: 8645)
        #expect(values.fill("https://{host}/approvals/discord")
            == AppRuntime.approvalsVendorURL(publicURL: publicURL, kind: .discord))
    }

    // MARK: Gating

    @Test func requiredStepLocksTheStepsAfterIt() {
        let guide = ApprovalGuides.slackApprovals // step 4 (index 3) is the first required one
        var progress = GuideProgress()
        #expect(!progress.isLocked(3, in: guide))
        #expect(progress.isLocked(4, in: guide))
        #expect(progress.isLocked(7, in: guide))
        progress.toggle(4, in: guide)
        #expect(!progress.isDone(4), "a locked step does not tick")
        progress.toggle(3, in: guide)
        #expect(!progress.isLocked(4, in: guide))
        #expect(progress.isLocked(5, in: guide), "step 5 is required too")
        progress.toggle(4, in: guide)
        progress.toggle(5, in: guide)
        #expect(!progress.isLocked(7, in: guide))
        progress.toggle(3, in: guide)
        #expect(!progress.isDone(3))
        #expect(progress.isDone(4), "later ticks stay")
        #expect(progress.isLocked(4, in: guide))
    }

    @Test func stepsBeforeTheFirstRequiredOneAreOpen() {
        let progress = GuideProgress()
        let guide = ApprovalGuides.tailscaleFunnel
        #expect((0 ... 2).allSatisfy { !progress.isLocked($0, in: guide) })
        #expect(progress.isLocked(3, in: guide))
    }

    @Test func ticksPersistPerMacUnderTheirKey() throws {
        let suite = "sereno.tests.guides.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GuideProgressStore(defaults: defaults)
        #expect(store.load("slack-approvals").done.isEmpty)
        store.save(GuideProgress(done: [0, 3]), for: "slack-approvals")
        #expect(defaults.array(forKey: "ui.guides.slack-approvals.done") as? [Int] == [0, 3])
        #expect(store.load("slack-approvals").done == [0, 3])
        #expect(store.load("discord-approvals").done.isEmpty)
    }
}

// MARK: - Parser of docs/guides/approvals-setup.md

/// Reads the guide document by its own rules: `## <title>` starts a guide; the first paragraph is the slug line,
/// the second the preface; `N. ` starts a step, indented lines continue it; `Open:`, `Copy:`, `Save as credential:`,
/// `Sereno:` and `Required` are directives; other lines after a directive are notes; unindented paragraphs after the
/// steps are the closing.
enum GuideDocumentParser {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func parse(_ text: String) throws -> [Guide] {
        let lines = text.components(separatedBy: "\n")
        var guides: [Guide] = []
        var index = lines.firstIndex { $0.hasPrefix("## ") } ?? lines.endIndex
        while index < lines.endIndex {
            let title = String(lines[index].dropFirst(3)).trimmingCharacters(in: .whitespaces)
            index += 1
            var block: [String] = []
            while index < lines.endIndex, !lines[index].hasPrefix("## ") {
                block.append(lines[index])
                index += 1
            }
            try guides.append(guide(title: title, block: block))
        }
        return guides
    }

    private static func paragraphs(_ lines: [String]) -> [String] {
        var result: [String] = []
        var current: [String] = []
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty {
                    result.append(current.joined(separator: " "))
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            result.append(current.joined(separator: " "))
        }
        return result
    }

    private static func isStepStart(_ line: String) -> Bool {
        line.firstMatch(of: #/^\d+\. /#) != nil
    }

    private static func guide(title: String, block: [String]) throws -> Guide {
        let firstStep = block.firstIndex(where: isStepStart) ?? block.endIndex
        let head = paragraphs(Array(block[..<firstStep]))
        guard head.count == 2, let slug = head[0].firstMatch(of: #/Slug `([a-z-]+)`/#)?.1 else {
            throw Failure(description: "head of \(title)")
        }
        var steps: [[String]] = []
        var closingLines: [String] = []
        for line in block[firstStep...] {
            if let match = line.firstMatch(of: #/^\d+\. (.*)$/#) {
                steps.append([String(match.1)])
            } else if line.hasPrefix("   "), closingLines.isEmpty, !steps.isEmpty {
                steps[steps.count - 1].append(String(line.dropFirst(3)))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if closingLines.isEmpty, !steps.isEmpty {
                    steps[steps.count - 1].append("")
                } else {
                    closingLines.append("")
                }
            } else {
                closingLines.append(line)
            }
        }
        return try Guide(
            slug: String(slug), title: title, preface: head[1], steps: steps.map(step),
            closing: paragraphs(closingLines)
        )
    }

    /// The data lines of a step, each written as a nested bullet; `Required` is the fifth, matched whole.
    static let markers = ["Open: ", "Copy: ", "Save as credential: ", "Sereno: "]

    /// The fenced value under a `Copy:` bullet whose line ends in `=`: the fence and every body line sit two spaces
    /// in, under the bullet's text. Returns the value and the index of the closing fence.
    private static func fencedValue(_ raw: [String], after copyLine: Int) throws -> (String, Int) {
        let indent = "  "
        var index = copyLine + 1
        guard index < raw.count, raw[index].hasPrefix(indent + "```") else {
            throw Failure(description: "no fence under \(raw[copyLine])")
        }
        index += 1
        var body: [String] = []
        while index < raw.count, !raw[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            let line = raw[index]
            guard line.isEmpty || line.hasPrefix(indent) else {
                throw Failure(description: "fence body not under its bullet: \(line)")
            }
            body.append(String(line.dropFirst(line.isEmpty ? 0 : indent.count)))
            index += 1
        }
        guard index < raw.count, raw[index] == indent + "```" else {
            throw Failure(description: "unclosed fence under \(raw[copyLine])")
        }
        return (body.joined(separator: "\n"), index)
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func step(_ raw: [String]) throws -> GuideStep {
        var text: [String] = []
        var notes: [String] = []
        var note: [String] = []
        var opens: [GuideLink] = []
        var copies: [GuideCopy] = []
        var credential: GuideCredential?
        var fields: [GuideField] = []
        var required = false
        var seenDirective = false
        func flush() {
            if !note.isEmpty {
                notes.append(note.joined(separator: " "))
                note = []
            }
        }
        var index = 0
        while index < raw.count {
            // A step's data lines are nested bullets ("- Open: …"), so the Docs page draws each on its own line;
            // a bullet that is not one of the five markers fails below rather than reading as text.
            let isBullet = raw[index].hasPrefix("- ")
            let line = isBullet ? String(raw[index].dropFirst(2)) : raw[index]
            let isMarker = line == "Required" || markers.contains(where: line.hasPrefix)
            guard isBullet == isMarker else {
                throw Failure(description: isBullet ? "unknown bullet: \(line)" : "not a nested bullet: \(line)")
            }
            if line.hasPrefix("Open: ") {
                flush()
                seenDirective = true
                guard let match = line.firstMatch(of: #/^Open: \*\*(.+?)\*\* <(https:\/\/[^>]+)>$/#) else {
                    throw Failure(description: line)
                }
                opens.append(GuideLink(title: String(match.1), url: String(match.2)))
            } else if line.hasPrefix("Copy: ") {
                flush()
                seenDirective = true
                guard let match = line.firstMatch(of: #/^Copy: \*\*(.+?)\*\* =(?: `(.+)`)?$/#) else {
                    throw Failure(description: line)
                }
                if let value = match.2 {
                    copies.append(GuideCopy(label: String(match.1), value: String(value)))
                } else {
                    let (value, end) = try fencedValue(raw, after: index)
                    copies.append(GuideCopy(label: String(match.1), value: value))
                    index = end
                }
            } else if line.hasPrefix("Save as credential: ") {
                flush()
                seenDirective = true
                guard let match = line.firstMatch(of: #/^Save as credential: `([a-z_]+)` \((\w+)\)$/#),
                      let kind = CredentialKind(rawValue: String(match.2).lowercased())
                else { throw Failure(description: line) }
                credential = GuideCredential(name: String(match.1), kind: kind)
            } else if line.hasPrefix("Sereno: ") {
                flush()
                seenDirective = true
                for name in line.dropFirst("Sereno: ".count).split(separator: ",") {
                    let title = name.trimmingCharacters(in: .whitespaces)
                    guard let field = GuideField(rawValue: title) else { throw Failure(description: title) }
                    fields.append(field)
                }
            } else if line == "Required" {
                flush()
                seenDirective = true
                required = true
            } else if line.isEmpty {
                flush()
            } else if seenDirective {
                note.append(line)
            } else {
                text.append(line)
            }
            index += 1
        }
        flush()
        return GuideStep(
            text: text.joined(separator: " "), notes: notes, opens: opens, copies: copies, credential: credential,
            fields: fields, required: required
        )
    }
}
