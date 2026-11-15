// ClipboardFragment — the canvas clipboard format (D-09, DESIGN §5 "Duplicate / clipboard", ADR 0027 §2).
//
// `{ format, format_version, actions, edges }`: the export format's envelope and its action/edge entries without
// the `flow` header, so a fragment is a subset of a `.flow.json` document (PRD §10 superset). Paste accepts
// either shape; anything else (plain text, another app's JSON) is ignored.

import FlowEngine
import FlowFormat
import Foundation

/// A copied selection of actions and the edges between them (D-09).
public struct ClipboardFragment: Sendable, Hashable, Codable {
    public var format: String
    public var formatVersion: Int
    public var actions: [FlowDocument.ActionEntry]
    public var edges: [Edge]

    enum CodingKeys: String, CodingKey {
        case format
        case formatVersion = "format_version"
        case actions, edges
    }

    public init(actions: [FlowDocument.ActionEntry], edges: [Edge]) {
        format = FlowFormat.formatIdentifier
        formatVersion = FlowFormat.formatVersion
        self.actions = actions
        self.edges = edges
    }

    /// The fragment of `flow` made of the actions in `slugs` (declaration order) and the edges among them.
    public init(copying slugs: Set<Slug>, from flow: Flow) {
        let actions = flow.actions.filter { slugs.contains($0.slug) }.map { action in
            FlowDocument.ActionEntry(
                slug: action.slug,
                type: action.type,
                name: action.name,
                config: action.config,
                position: action.position,
                notes: action.notes.isEmpty ? nil : action.notes,
                enabled: action.enabled ? nil : false
            )
        }
        let edges = flow.edges.filter { slugs.contains($0.from) && slugs.contains($0.to) }
        self.init(actions: actions, edges: edges)
    }

    /// Pretty, key-sorted JSON — the same formatting as `FlowFormat.encode` (PRD §10).
    public func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard let text = String(bytes: data, encoding: .utf8) else {
            throw EncodingError.invalidValue(self, .init(codingPath: [], debugDescription: "Not UTF-8"))
        }
        return text
    }

    /// Reads clipboard text as a full `.flow.json` export or a fragment; `nil` for anything else (D-09:
    /// "pasting non-JSON text does nothing"), including a fragment of another format or an unsupported version, and
    /// text larger than ``ImportPlan/maxFileBytes`` (the guard the list paste and Import have: canvas ⌘V decodes on
    /// the main actor, so an oversized clipboard is refused before any parsing).
    public static func decode(_ text: String) -> ClipboardFragment? {
        guard text.utf8.count <= ImportPlan.maxFileBytes else { return nil }
        let data = Data(text.utf8)
        if let document = try? FlowFormat.decode(data) {
            return ClipboardFragment(actions: document.actions, edges: document.edges)
        }
        guard let fragment = try? JSONDecoder().decode(ClipboardFragment.self, from: data),
              fragment.format == FlowFormat.formatIdentifier,
              (1 ... FlowFormat.formatVersion).contains(fragment.formatVersion),
              !fragment.actions.isEmpty
        else { return nil }
        return fragment
    }
}

// MARK: - Pasting

public extension Flow {
    /// `fragment`'s actions added to this Flow with fresh ids and fresh unique slugs, every template reference
    /// between them rewritten with `Template.renaming` (D-09, D-12), positions moved so the fragment's top-left
    /// lands on `origin` (or offset 24 pt when `origin` is `nil`), and the fragment's edges re-added where
    /// `canConnect` allows. Returns the new Flow and the pasted slugs, in fragment order.
    func pasting(_ fragment: ClipboardFragment, at origin: Point?) -> (flow: Flow, pasted: [Slug]) {
        var taken = Set(usedSlugs)
        var mapping: [Slug: Slug] = [:]
        for entry in fragment.actions where mapping[entry.slug] == nil {
            let fresh = entry.slug.uniqued(against: taken)
            taken.insert(fresh)
            mapping[entry.slug] = fresh
        }
        let minX = fragment.actions.map(\.position.x).min() ?? 0
        let minY = fragment.actions.map(\.position.y).min() ?? 0
        let dx = origin.map { $0.x - minX } ?? FlowPlacement.duplicateOffset
        let dy = origin.map { $0.y - minY } ?? FlowPlacement.duplicateOffset

        var result = self
        var pasted: [Slug] = []
        var seen: Set<Slug> = []
        for entry in fragment.actions where seen.insert(entry.slug).inserted {
            guard let slug = mapping[entry.slug] else { continue }
            let config = entry.config.mapValues { $0.mappingStrings { Self.rewriting($0, mapping) } }
            result.actions.append(Action(
                slug: slug,
                type: entry.type,
                name: entry.name,
                config: config,
                position: entry.position.offset(dx: dx, dy: dy),
                notes: entry.notes ?? "",
                enabled: entry.enabled ?? true
            ))
            pasted.append(slug)
        }
        for edge in fragment.edges {
            guard let from = mapping[edge.from], let to = mapping[edge.to] else { continue }
            let mapped = Edge(from: from, port: edge.port, to: to)
            if result.canConnect(mapped) {
                result = result.addingEdge(mapped)
            }
        }
        return (result, pasted)
    }

    /// Rewrites every root in `mapping` at once: through temporary names first, so a chain such as `a → a_2`,
    /// `a_2 → a_3` cannot rename a reference twice.
    internal static func rewriting(_ source: String, _ mapping: [Slug: Slug]) -> String {
        let changes = mapping.filter { $0.key != $0.value }.sorted { $0.key < $1.key }
        guard !changes.isEmpty, source.contains("{{") else { return source }
        let reserved = Set(mapping.keys.map(\.rawValue)).union(mapping.values.map(\.rawValue))
        var temporaries: [String] = []
        var text = source
        for (index, change) in changes.enumerated() {
            var temporary = "zz_paste_\(index)"
            while reserved.contains(temporary) {
                temporary += "_"
            }
            temporaries.append(temporary)
            text = Template.renaming(text, root: change.key.rawValue, to: temporary)
        }
        for (index, change) in changes.enumerated() {
            text = Template.renaming(text, root: temporaries[index], to: change.value.rawValue)
        }
        return text
    }
}
