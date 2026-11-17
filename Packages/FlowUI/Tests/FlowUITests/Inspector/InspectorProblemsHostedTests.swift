// InspectorProblemsHostedTests — the inspector hosted offscreen (as in `SectionGridHarness`): every problem's
// sentence is on screen at most once (D-137: the banner no longer repeats the field's line), the field problem is
// there, and the field-less one is the top line (or, for HTTP Request, waits in the pill, D-138).

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowEngine
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Part of the serialized hosted suite: `InspectorProblemProbe` is global.
    extension SectionGridInvalidationTests {
        @MainActor
        private final class HostedInspector {
            let window: NSWindow
            let host: NSHostingView<AnyView>

            init(document: EditorDocument, slug: Slug) {
                let action = document.flow.actions.first { $0.slug == slug }
                host = NSHostingView(rootView: AnyView(Group {
                    if let action {
                        ActionInspector(document: document, model: nil, action: action, data: InspectorData())
                    }
                }))
                let size = CGSize(width: DesignTokens.Metrics.inspectorWidth, height: 900)
                window = NSWindow(
                    contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                    backing: .buffered, defer: false
                )
                window.isReleasedWhenClosed = false
                window.contentView = host
                host.frame = CGRect(origin: .zero, size: size)
            }

            func settle() async {
                await HostedSettle.wait(host: host, window: window) {
                    InspectorProblemProbe.shown.values.reduce(0, +)
                }
            }

            func close() {
                window.contentView = nil
                window.close()
            }
        }

        private func document(_ actions: [Action]) -> EditorDocument {
            EditorDocument(
                flow: Flow(slug: "f", name: "F", actions: actions), runtime: nil, clipboard: MemoryClipboard(),
                autosaveDelay: nil
            )
        }

        @Test("Inspector: no problem's text is on screen twice (Notify: field line and the top line)")
        func inspectorProblemsShowOnceForm() async {
            InspectorProblemProbe.reset()
            let document = document([
                Action(slug: "start", type: .webhook, name: "Hook", config: ["path": "x"]),
                Action(slug: "tell", type: .notify, name: "Tell", config: ["title": "{{ nope.value }}"]),
            ])
            let hosted = HostedInspector(document: document, slug: "tell")
            defer { hosted.close() }
            await hosted.settle()
            let texts = InspectorProblemProbe.texts.filter { $0.value > 0 }
            #expect(texts.values.allSatisfy { $0 == 1 }, "\(texts)")
            #expect(texts["1 unresolved reference"] == 1, "the field's line: \(texts)")
            #expect(texts["Not reachable from any trigger."] == 1, "the top line: \(texts)")
        }

        @Test("Inspector: HTTP Request shows the URL problem once, under the bar; the field-less one waits in the pill")
        func inspectorProblemsShowOnceHTTP() async {
            InspectorProblemProbe.reset()
            let document = document([
                Action(slug: "start", type: .webhook, name: "Hook", config: ["path": "x"]),
                Action(slug: "web", type: .httpRequest, name: "Web"),
            ])
            let hosted = HostedInspector(document: document, slug: "web")
            defer { hosted.close() }
            await hosted.settle()
            let texts = InspectorProblemProbe.texts.filter { $0.value > 0 }
            #expect(texts.values.allSatisfy { $0 == 1 }, "\(texts)")
            #expect(texts["Request URL is required."] == 1, "\(texts)")
            #expect(texts["Not reachable from any trigger."] == nil, "no top line for HTTP Request: \(texts)")
        }
    }
#endif
