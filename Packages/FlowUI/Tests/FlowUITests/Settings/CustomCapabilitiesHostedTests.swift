// CustomCapabilitiesHostedTests — the Custom capabilities pane on `SectionGrid` (D-130), hosted offscreen as in
// `SectionGridHarness`: its rows draw, a selection redraws only the rows it changes, starting an inline name edit and a
// sort from the header binding redraw no row, and with no custom capability the empty state replaces the rows.

#if canImport(AppKit) && DEBUG
    import AppKit
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Part of the serialized section-grid suite: every hosted table counts bodies through the one global probe.
    extension SectionGridInvalidationTests {
        @MainActor
        private final class HostedCapabilities {
            let model: CustomCapabilitiesModel
            let window: NSWindow
            let host: NSHostingView<AnyView>

            init(model: CustomCapabilitiesModel) {
                self.model = model
                host = NSHostingView(rootView: AnyView(
                    CustomCapabilitiesContent(model: model, filterPresentation: .constant(TableFilterPresentation()))
                ))
                let size = CGSize(width: 1000, height: 520)
                window = NSWindow(
                    contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                    backing: .buffered, defer: false
                )
                window.isReleasedWhenClosed = false
                window.contentView = host
                host.frame = CGRect(origin: .zero, size: size)
            }

            func settle() async {
                await HostedSettle.wait(host: host, window: window)
            }

            func count(_ action: () -> Void) async -> Int {
                await settle()
                SectionGridProbe.reset()
                action()
                await settle()
                return SectionGridProbe.rows
            }

            func close() {
                window.contentView = nil
                window.close()
            }
        }

        private func capabilitiesModel(empty: Bool = false) async -> CustomCapabilitiesModel {
            let fake = CapabilityFixtures.FakeService(
                listings: empty ? [] : [CapabilityFixtures.listing(CapabilityFixtures.consumptionAlias)],
                devices: empty ? [] : CapabilityFixtures.devices
            )
            return await CapabilityFixtures.model(fake)
        }

        @Test("Custom capabilities: rows draw; a selection redraws the rows it changes; a name edit redraws no row")
        func customCapabilitiesRowsAndSelection() async {
            let model = await capabilitiesModel()
            SectionGridProbe.reset()
            let hosted = HostedCapabilities(model: model)
            defer { hosted.close() }
            await hosted.settle()
            #expect(SectionGridProbe.rows >= 3, "three characteristics drew: \(SectionGridProbe.rows)")
            let selected = await hosted.count { model.selection = CapabilityFixtures.vibrationID }
            #expect(selected == 1, "\(selected)")
            let moved = await hosted.count { model.selection = CapabilityFixtures.counterID }
            #expect(moved >= 1 && moved <= 2, "\(moved)")
            let editing = await hosted.count { model.beginNameEdit(CapabilityFixtures.counterID) }
            #expect(editing <= 1, "only the edited row's selection may redraw it, never the list: \(editing)")
            let cancelled = await hosted.count { model.cancelNameEdit() }
            #expect(cancelled == 0, "\(cancelled)")
        }

        @Test("Custom capabilities: a sort from the header binding reorders without redrawing a row")
        func customCapabilitiesSort() async {
            let model = await capabilitiesModel()
            let hosted = HostedCapabilities(model: model)
            defer { hosted.close() }
            let redrawn = await hosted.count {
                model.setGridSort(SectionGridSort(column: "devices", ascending: false))
            }
            #expect(redrawn == 0, "\(redrawn)")
            #expect(model.visibleRows.first?.id == CapabilityFixtures.consumptionID)
        }

        @Test("Custom capabilities: none at all, the empty state, no rows")
        func customCapabilitiesEmpty() async {
            let model = await capabilitiesModel(empty: true)
            SectionGridProbe.reset()
            let hosted = HostedCapabilities(model: model)
            defer { hosted.close() }
            await hosted.settle()
            #expect(model.emptyState == .noCustom)
            #expect(SectionGridProbe.rows == 0)
            #expect(SectionGridProbe.grids > 0, "the grid (header and overlay) drew")
        }
    }
#endif
