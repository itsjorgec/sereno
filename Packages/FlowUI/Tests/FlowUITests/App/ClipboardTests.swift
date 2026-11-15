// ClipboardTests — ⌘C / ⌘X / ⌘V as export-format JSON (D-09, ADR 0027 §2).

import CoreGraphics
import FlowEngine
import FlowFormat
@testable import FlowUI
import Foundation
import Testing

@Suite("Clipboard")
@MainActor
struct ClipboardTests {
    @Test("copy writes { format, format_version, actions, edges } with only the edges among the selection")
    func copyFormat() throws {
        let clipboard = MemoryClipboard()
        let document = try UITest.document(clipboard: clipboard)
        #expect(document.copy(["lamp", "notify"], cut: false))
        let text = try #require(clipboard.string)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["format", "format_version", "actions", "edges"])
        #expect(object["format"] as? String == FlowFormat.formatIdentifier)
        let fragment = try #require(ClipboardFragment.decode(text))
        #expect(fragment.actions.map(\.slug) == ["lamp", "notify"])
        #expect(fragment.edges == [Edge(from: "lamp", to: "notify")])
        #expect(!document.copy([], cut: false))
    }

    @Test("copy masks a typed token and keeps credential references and the webhook secret name")
    func copyRedacts() throws {
        let clipboard = MemoryClipboard()
        let flow = Flow(
            slug: "leaky", name: "Leaky",
            actions: [
                Action(slug: "hook", type: .webhook, name: "Hook", config: ["secret": "webhook.leaky.hook"]),
                Action(
                    slug: "call", type: .httpRequest, name: "Call",
                    config: ["headers": [
                        "Authorization": "Bearer abcdefghijklmnopqrstuvwxyz0123456789",
                        "X-Key": "{{ credentials.api_key }}",
                    ]],
                    position: Point(x: 0, y: 140)
                ),
            ],
            edges: [Edge(from: "hook", to: "call")]
        )
        let document = try UITest.document(flow, clipboard: clipboard)
        document.credentialNames = ["webhook.leaky.hook", "api_key"]
        #expect(document.copy(["hook", "call"], cut: false))
        let text = try #require(clipboard.string)
        #expect(!text.contains("abcdefghijklmnopqrstuvwxyz0123456789"))
        #expect(text.contains("{{ credentials.api_key }}"))
        #expect(text.contains("webhook.leaky.hook"))
        #expect(text.contains(SecretRedactor.mask))
        // Without the name known, the webhook secret is masked like any value under a `secret` key.
        document.credentialNames = []
        #expect(document.copy(["hook"], cut: false))
        #expect(try !#require(clipboard.string).contains("webhook.leaky.hook"))
    }

    @Test("copy then paste round-trips with fresh slugs and references rewritten to the pasted copies")
    func roundTrip() throws {
        let clipboard = MemoryClipboard()
        let document = try UITest.document(clipboard: clipboard)
        document.setSelection(["lamp", "notify"])
        document.copySelection(cut: false)
        document.paste(at: CGPoint(x: 400, y: 0))
        let lamp = try #require(document.flow.action("lamp_2"))
        let notify = try #require(document.flow.action("notify_2"))
        #expect(lamp.position == Point(x: 400, y: 0))
        #expect(notify.position == Point(x: 400, y: 140))
        #expect(notify.config["title"] == "{{ lamp_2.on }}")
        #expect(notify.config["body"] == "{{ start.fired_at }}")
        #expect(document.flow.edges.contains(Edge(from: "lamp_2", to: "notify_2")))
        #expect(document.selection == ["lamp_2", "notify_2"])
        #expect(document.flow.actions.count == 5)
    }

    @Test("a fragment whose slugs collide in a chain (a, a_2) rewrites every reference exactly once")
    func collisionChain() throws {
        let fragment = ClipboardFragment(
            actions: [
                FlowDocument.ActionEntry(slug: "lamp", type: .transform, name: "A", config: ["x": "{{ lamp_2.v }}"]),
                FlowDocument.ActionEntry(slug: "lamp_2", type: .transform, name: "B", config: ["x": "{{ lamp.v }}"]),
            ],
            edges: [Edge(from: "lamp", to: "lamp_2")]
        )
        // The Flow has `lamp`, so the fragment's `lamp` becomes `lamp_2` and its `lamp_2` becomes `lamp_2_2`: a
        // one-at-a-time rename would turn `{{ lamp.v }}` into `lamp_2` and then into `lamp_2_2`.
        let document = try UITest.document()
        let pasted = try document.paste(fragment.encoded(), at: nil)
        #expect(pasted == ["lamp_2", "lamp_2_2"])
        #expect(document.flow.action("lamp_2")?.config["x"] == "{{ lamp_2_2.v }}")
        #expect(document.flow.action("lamp_2_2")?.config["x"] == "{{ lamp_2.v }}")
        #expect(document.flow.edges.contains(Edge(from: "lamp_2", to: "lamp_2_2")))
        #expect(document.flow.action("lamp_2")?.position == Point(x: 24, y: 24))
    }

    @Test("paste accepts a full .flow.json export")
    func pasteFullExport() throws {
        let export = try FlowExporter.document(from: UITest.chain()) { _ in nil }
        let text = try #require(String(bytes: FlowFormat.encode(export), encoding: .utf8))
        let document = try UITest.document()
        let pasted = document.paste(text, at: CGPoint(x: 1000, y: 1000))
        #expect(pasted == ["start_2", "lamp_2", "notify_2"])
        #expect(document.flow.edges.contains(Edge(from: "start_2", to: "lamp_2")))
    }

    @Test("non-JSON text, foreign JSON, another format and an empty fragment paste nothing")
    func pasteRejects() throws {
        let document = try UITest.document()
        let foreign = #"{"actions": [{"slug": "x", "type": "delay", "name": "X", "config": {}, "#
            + #""position": {"x": 0, "y": 0}}]}"#
        let wrongFormat = #"{"format": "other", "format_version": 1, "actions": [], "edges": []}"#
        let empty = try ClipboardFragment(actions: [], edges: []).encoded()
        for text in ["hello", "{", foreign, wrongFormat, empty] {
            #expect(document.paste(text, at: nil).isEmpty)
        }
        let clipboard = MemoryClipboard()
        let emptyBoard = try UITest.document(clipboard: clipboard)
        #expect(emptyBoard.paste(at: nil).isEmpty)
        #expect(!document.canUndo)
    }

    @Test("a clipboard larger than the import limit is refused before decoding (security review 2026-11-15)")
    func pasteRefusesOversizedText() throws {
        let fragment = try ClipboardFragment(
            actions: [FlowDocument.ActionEntry(slug: "wait", type: .delay, name: "Wait", config: ["duration": "1s"])],
            edges: []
        ).encoded()
        #expect(ClipboardFragment.decode(fragment) != nil)
        // Still valid JSON (trailing whitespace), one byte over the limit the list paste and Import use.
        let oversized = fragment + String(repeating: " ", count: ImportPlan.maxFileBytes - fragment.utf8.count + 1)
        #expect(ClipboardFragment.decode(oversized) == nil)
        let document = try UITest.document()
        #expect(document.paste(oversized, at: nil).isEmpty)
        #expect(!document.canUndo)
    }

    @Test("cut copies and deletes, reconnecting through")
    func cut() throws {
        let clipboard = MemoryClipboard()
        let document = try UITest.document(clipboard: clipboard)
        document.setSelection(["lamp"])
        document.copySelection(cut: true)
        #expect(document.flow.action("lamp") == nil)
        #expect(document.flow.edges == [Edge(from: "start", to: "notify")])
        #expect(clipboard.string?.contains("\"lamp\"") == true)
    }
}
