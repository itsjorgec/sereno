// PanelPreviewHostedTests — the editor's Preview pane hosted offscreen (`SectionTableHost`): each visualization draws
// the card's body for it over one fixed result, Rows draws the grid, and the idle, empty, failed and timed-out
// states draw the card's state (D-66, note 2026-11-14). `PanelPreviewProbe` (DEBUG) records what the pane drew.

#if canImport(AppKit) && DEBUG
    import FlowEngine
    import FlowStore
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Part of the serialized hosted suite (one offscreen window at a time).
    extension SectionGridInvalidationTests {
        private func hostPreview(_ model: PanelEditorModel) async -> SectionTableHost {
            PanelPreviewProbe.reset()
            let hosted = SectionTableHost(PanelPreviewPane(model: model), size: CGSize(width: 900, height: 420))
            await settlePreview(hosted)
            return hosted
        }

        private func settlePreview(_ hosted: SectionTableHost) async {
            await HostedSettle.wait(host: hosted.host, window: hosted.window) { PanelPreviewProbe.drawn.count }
        }

        @Test("Preview pane: each visualization draws its card body; Rows draws the grid")
        func previewVisualizations() async {
            let model = PanelPreviewTests.model(.stat)
            await model.runPreview()
            let hosted = await hostPreview(model)
            defer { hosted.close() }
            #expect(PanelPreviewProbe.drawn.last == "stat")
            for (visualization, kind) in [(Visualization.table, "table"), (.bar, "bar"), (.line, "line")] {
                model.setVisualization(visualization)
                await settlePreview(hosted)
                #expect(PanelPreviewProbe.drawn.last == kind, "\(visualization)")
            }
            model.previewMode = .rows
            await settlePreview(hosted)
            #expect(PanelPreviewProbe.drawn.last == "rows")
            model.setVisualization(.table)
            await settlePreview(hosted)
            #expect(PanelPreviewProbe.drawn.last == "rows", "Rows on a table panel is still the plain grid")
            model.previewMode = .visualization
            await settlePreview(hosted)
            #expect(PanelPreviewProbe.drawn.last == "table")
            #expect(model.previewRuns == 1)
        }

        @Test("Preview pane: idle, empty, failed and timed-out runs draw the card's states")
        func previewStates() async {
            let idle = PanelPreviewTests.model()
            var hosted = await hostPreview(idle)
            #expect(PanelPreviewProbe.drawn.last == "idle")
            hosted.close()

            let empty = PanelPreviewTests.model(.bar) { PanelPreviewTests.empty }
            await empty.runPreview()
            hosted = await hostPreview(empty)
            #expect(PanelPreviewProbe.drawn.last == "problem")
            hosted.close()

            let failed = PanelPreviewTests.model {
                throw QueryError(kind: .sqlite, message: "no such column: foo", offset: 7)
            }
            await failed.runPreview()
            hosted = await hostPreview(failed)
            #expect(PanelPreviewProbe.drawn.last == "failed")
            hosted.close()

            let slow = PanelPreviewTests.model { throw QueryError(kind: .timedOut(.seconds(2)), message: "slow") }
            await slow.runPreview()
            hosted = await hostPreview(slow)
            #expect(PanelPreviewProbe.drawn.last == "timedOut")
            hosted.close()
        }
    }
#endif
