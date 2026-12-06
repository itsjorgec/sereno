// DocExampleCard — a `json sereno-example` block, or a link to a bundled skill example, as a card (D-178, ADR 0043
// §7): the Flows (or Dashboards) symbol, "Flow · <name>" and its description, Copy (D-129) and Open in Sereno, then the
// JSON in the code-block look with the `json.*` colours, collapsed to 12 lines with "Show all N lines". Open in Sereno
// goes through the ⌘V import sheet (`AppModel.openDocsExample`), into the selected home and disabled. An example that
// does not decode in this build is plain code with no buttons and the warning line.

import FlowFormat
import Foundation
import SwiftUI

/// What the card says about its document, read without importing it.
struct DocExampleSummary: Equatable {
    enum Kind: Equatable {
        case flow
        case dashboard
    }

    let kind: Kind
    let name: String
    let description: String?

    /// The document's kind, name and description; nil when it does not decode as a Flow or dashboard of this build.
    static func read(_ json: String) -> DocExampleSummary? {
        let data = Data(json.utf8)
        if ImportPlan.isFlowDocument(data), let document = try? FlowFormat.decode(data) {
            return DocExampleSummary(kind: .flow, name: document.flow.name, description: document.flow.description)
        }
        if ImportPlan.isDashboardDocument(data), let document = try? DashboardExportDocument.decode(data) {
            return DocExampleSummary(kind: .dashboard, name: document.dashboard.name, description: nil)
        }
        return nil
    }

    var title: String {
        switch kind {
        case .flow: "Flow · \(name)"
        case .dashboard: "Dashboard · \(name)"
        }
    }

    var symbol: String {
        switch kind {
        case .flow: AppSection.flows.symbol
        case .dashboard: AppSection.dashboards.symbol
        }
    }

    static let doesNotOpen = "This example doesn't open in this version."
}

/// JSON syntax colours for a code block (D-178 `json.*` tokens): keys, strings, numbers, booleans and null.
enum DocJSONHighlighter {
    static func highlight(_ text: String) -> AttributedString {
        var result = AttributedString()
        let characters = Array(text)
        var index = 0
        var plain = ""
        func flushPlain() {
            if !plain.isEmpty {
                result += AttributedString(plain)
                plain = ""
            }
        }
        func append(_ piece: String, _ color: Color) {
            flushPlain()
            var attributed = AttributedString(piece)
            attributed.foregroundColor = color
            result += attributed
        }
        while index < characters.count {
            let character = characters[index]
            if character == "\"" {
                var end = index + 1
                while end < characters.count, characters[end] != "\"" {
                    end += characters[end] == "\\" ? 2 : 1
                }
                end = min(end, characters.count - 1)
                let string = String(characters[index ... end])
                var next = end + 1
                while next < characters.count, characters[next] == " " {
                    next += 1
                }
                let isKey = next < characters.count && characters[next] == ":"
                append(string, isKey ? DesignTokens.Colors.jsonKey : DesignTokens.Colors.jsonString)
                index = end + 1
            } else if character == "-" || character.isNumber {
                var end = index
                while end < characters.count, "-+.eE0123456789".contains(characters[end]) {
                    end += 1
                }
                append(String(characters[index ..< end]), DesignTokens.Colors.jsonNumber)
                index = end
            } else if let word = ["true", "false", "null"].first(where: { matches($0, characters, at: index) }) {
                append(word, word == "null" ? DesignTokens.Colors.jsonNull : DesignTokens.Colors.jsonBool)
                index += word.count
            } else {
                plain.append(character)
                index += 1
            }
        }
        flushPlain()
        return result
    }

    private static func matches(_ word: String, _ characters: [Character], at index: Int) -> Bool {
        let end = index + word.count
        return end <= characters.count && String(characters[index ..< end]) == word
    }
}

struct DocExampleCard: View {
    let json: String
    let onOpen: (String) -> Void
    @State private var expanded = false

    var body: some View {
        let summary = DocExampleSummary.read(json)
        let lines = json.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 0) {
            if let summary {
                header(summary)
            } else {
                Label(DocExampleSummary.doesNotOpen, systemImage: "exclamationmark.triangle")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.warning)
                    .padding(DesignTokens.Spacing.sp3)
            }
            ShellHairline()
            let limit = DesignTokens.Metrics.Docs.exampleCollapsedLines
            let shown = expanded || lines.count <= limit ? json : lines.prefix(limit).joined(separator: "\n")
            ScrollView(.horizontal) {
                Text(summary == nil ? AttributedString(shown) : DocJSONHighlighter.highlight(shown))
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(DesignTokens.Spacing.sp3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignTokens.Colors.surfaceSunken)
            .accessibilityLabel("Code, \(lines.count) lines")
            if lines.count > limit {
                TextButton(expanded ? "Show less" : "Show all \(lines.count) lines") { expanded.toggle() }
                    .padding(.horizontal, DesignTokens.Spacing.sp2)
                    .padding(.vertical, DesignTokens.Spacing.sp1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DesignTokens.Colors.surfaceSunken)
            }
        }
        .background(DesignTokens.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
        )
        .tokenShadow(.node)
        .accessibilityElement(children: .contain)
    }

    private func header(_ summary: DocExampleSummary) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: summary.symbol)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD))
                .foregroundStyle(DesignTokens.Colors.accent)
                .frame(
                    width: DesignTokens.Metrics.Docs.exampleIconTile,
                    height: DesignTokens.Metrics.Docs.exampleIconTile
                )
                .background(
                    DesignTokens.Colors.surfaceSunken,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(summary.title)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                if let description = summary.description, !description.isEmpty {
                    Text(description)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: DesignTokens.Spacing.sp2)
            CopyButton("Copy") { CopyJSON.copyToPasteboard(json) }
            SecondaryButton("Open in Sereno", density: .dense) { onOpen(json) }
                .help("Opens the import sheet. It starts disabled.")
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp2)
    }
}

#Preview("Example card") {
    ControlPreviewPair {
        DocExampleCard(json: """
        {
          "format": "sereno.flow",
          "format_version": 1,
          "flow": { "slug": "hello", "name": "Hello", "description": "Says hello." },
          "actions": [], "edges": []
        }
        """) { _ in }
        DocExampleCard(json: "{ \"format\": \"sereno.flow\", \"format_version\": 99 }") { _ in }
    }
}
