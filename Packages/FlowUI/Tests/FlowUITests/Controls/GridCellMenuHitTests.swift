// GridCellMenuHitTests — a right-click anywhere in a table cell opens that cell's menu (D-141 note 2026-12-02): on its
// text, in its padding and on a blank value alike. Before the fix only the drawn text hit-tested, so a right-click
// beside it found no menu. A right mouse-down at a point is sent to the hosting view's `menu(for:)`, the call AppKit
// makes to open a context menu; it answers `nil` where no view with a menu takes the point.

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowEngine
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Nested in the serialized section-grid suite: hosted grids draw through the global probes the count tests read.
    extension SectionGridInvalidationTests {
        @Suite("A cell's menu opens anywhere in the cell", .timeLimit(.minutes(2)))
        @MainActor
        struct GridCellMenuHitTests {
            private typealias Look = DesignTokens.Metrics.TableLook

            /// The menu a right-click at `point` (top-left origin, in the host) would open, if any.
            private func menu(in host: NSView, window: NSWindow, at point: CGPoint) -> NSMenu? {
                let location = CGPoint(x: point.x, y: host.bounds.height - point.y)
                guard let event = NSEvent.mouseEvent(
                    with: .rightMouseDown, location: location, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) else { return nil }
                return host.menu(for: event)
            }

            /// The xs across one row band, every 6 pt from the table's leading edge to `width`.
            private func misses(
                in host: NSView, window: NSWindow, row: Int, width: CGFloat, expecting title: String
            ) -> [CGFloat] {
                let y = Look.headerHeight + (CGFloat(row) + 0.5) * Look.rowHeight
                return stride(from: CGFloat(4), through: width, by: 6).filter { x in
                    let titles = menu(in: host, window: window, at: CGPoint(x: x, y: y))?.items.map(\.title) ?? []
                    return !titles.contains(title)
                }
            }

            @Test("section grid: text, padding and a blank cell all open the row's menu")
            func sectionGrid() async {
                let harness = await SectionGridHarness(rowCount: 4) { _ in
                    AnyView(Button("Fixture row menu") {})
                }
                defer { harness.close() }
                // A blank value: the Room column draws no text in any row.
                for index in harness.model.rows.indices {
                    harness.model.rows[index].room = ""
                }
                await harness.settle()
                // Name 240 + Room 140 + Value 96 at their ideal widths, inside the row's insets.
                for row in 0 ..< 2 {
                    let misses = misses(
                        in: harness.host, window: harness.window, row: row, width: 480, expecting: "Fixture row menu"
                    )
                    #expect(misses.isEmpty, "row \(row): no menu at x = \(misses)")
                }
            }

            @Test("data grid: frozen and normal cells, text, padding and a blank cell all open the row's menu")
            func dataGrid() async throws {
                DataGridProbe.reset()
                let harness = try await DataGridHarness(rowCount: 4)
                defer { harness.close() }
                // A blank value in the `previous` column of every row.
                harness.rows = harness.rows.map { row in
                    var values = row.values
                    values[6] = .string("")
                    return FixtureRow(id: row.id, values: values)
                }
                await harness.model.reloadPage()
                await harness.settle()
                let width = harness.model.grid.widths.values.reduce(0, +)
                for row in 0 ..< 2 {
                    let misses = misses(
                        in: harness.host, window: harness.window, row: row,
                        width: min(max(width, 700), harness.host.bounds.width - 8), expecting: "Copy JSON"
                    )
                    #expect(misses.isEmpty, "row \(row): no menu at x = \(misses)")
                }
            }
        }
    }
#endif
