// SectionGridHarness — hosts a real `SectionGrid` over an invented list (500 rows by default, optionally with a closing
// group) in an offscreen `NSHostingView` inside an `NSWindow` that is never shown, so tests can count how many grid,
// header-cell and row bodies a hover, a selection, a value change or a resize evaluates (`SectionGridProbe`). The
// approach is `DataGridHarness`'s: macOS-hosted SwiftUI is not Catalyst, but invalidation is the same engine.

#if canImport(AppKit) && DEBUG
    import AppKit
    @testable import FlowUI
    import Foundation
    import Observation
    import SwiftUI

    struct SectionGridFixtureItem: Identifiable, Equatable {
        let id: Int
        var name: String
        var room: String
        var value: Double
    }

    @MainActor
    @Observable
    final class SectionGridFixtureModel {
        var rows: [SectionGridFixtureItem]
        var groupRows: [SectionGridFixtureItem]?
        var groupExpanded = false
        var sort = SectionGridSort(column: "name")
        var selection: Int?
        var widths: [String: CGFloat] = [:]
        var opened: [Int] = []

        init(rows: [SectionGridFixtureItem], groupRows: [SectionGridFixtureItem]?) {
            self.rows = rows
            self.groupRows = groupRows
        }
    }

    struct SectionGridFixtureView: View {
        @Bindable var model: SectionGridFixtureModel
        let hover: SectionGridHeaderHover
        /// A row menu, for the tests that open a cell's context menu; the count tests pass none.
        var rowMenu: (@MainActor (SectionGridFixtureItem) -> AnyView)?

        var body: some View {
            SectionGrid(
                "Fixture",
                rows: model.rows,
                columns: [
                    SectionGridColumn("Name", id: "name", width: (160, 240)) { item in
                        SectionGridText(item.name, style: .primary)
                    },
                    SectionGridColumn("Room", id: "room", width: (100, 140)) { item in
                        SectionGridText(item.room)
                    },
                    SectionGridColumn("Value", id: "value", width: (64, 96), alignment: .numeric) { item in
                        SectionGridText(String(format: "%.1f", item.value), isNumeric: true)
                    },
                ],
                sort: $model.sort,
                selection: $model.selection,
                onOpen: { model.opened.append($0) },
                group: model.groupRows.map { rows in
                    SectionGridGroup(
                        title: "Other accessories", count: rows.count, isExpanded: $model.groupExpanded, rows: rows
                    ) { column in
                        if column == "name" {
                            Text("Other accessories")
                        }
                    }
                },
                columnWidths: $model.widths,
                // A stand-in accessory that reads the hover flag, as D-106's menu button will.
                headerAccessory: { _, hovered in AnyView(Text(hovered ? "▾" : " ")) },
                rowMenu: rowMenu,
                hover: hover
            )
        }
    }

    /// The one wait every hosted table test uses. Load-independent: it suspends (never spins the main run loop) in
    /// 20 ms passes, each laying out and displaying the host, and returns only once at least `minimumPasses` have run
    /// AND `signal()` (the probe counters) has not changed for `quietPasses` passes in a row, bounded at
    /// `maximumPasses` (about 2 s, longer when the machine is slow, as each pass sleeps at least 20 ms). A test that
    /// expects no redraw therefore still gives the update a real chance to arrive before it reads zero.
    @MainActor
    enum HostedSettle {
        static func wait(
            host: NSView, window: NSWindow, minimumPasses: Int = 4, quietPasses: Int = 3, maximumPasses: Int = 100,
            signal: @MainActor ()
                -> Int = { SectionGridProbe.grids + SectionGridProbe.headerCells + SectionGridProbe.rows }
        ) async {
            var quiet = 0
            for pass in 0 ..< maximumPasses {
                let before = signal()
                try? await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                quiet = signal() == before ? quiet + 1 : 0
                if pass + 1 >= minimumPasses, quiet >= quietPasses {
                    return
                }
            }
        }
    }

    @MainActor
    final class SectionGridHarness {
        let model: SectionGridFixtureModel
        let hover = SectionGridHeaderHover()
        let window: NSWindow
        let host: NSHostingView<SectionGridFixtureView>

        init(
            rowCount: Int = 500, groupCount: Int? = nil, size: CGSize = CGSize(width: 1100, height: 760),
            rowMenu: (@MainActor (SectionGridFixtureItem) -> AnyView)? = nil
        ) async {
            model = SectionGridFixtureModel(
                rows: (0 ..< rowCount).map(Self.item),
                groupRows: groupCount.map { count in (0 ..< count).map { Self.item(10000 + $0) } }
            )
            host = NSHostingView(rootView: SectionGridFixtureView(model: model, hover: hover, rowMenu: rowMenu))
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            await settle()
            if ProcessInfo.processInfo.environment["GRID_PROBE_PRINT"] != nil {
                print("section grid probe (first layout):", Counts.now)
            }
        }

        static func item(_ index: Int) -> SectionGridFixtureItem {
            let rooms = ["Kitchen", "Living Room", "Bedroom", "Hall", "Office"]
            return SectionGridFixtureItem(
                id: index, name: "Device \(index)", room: rooms[index % rooms.count], value: Double(index % 40)
            )
        }

        /// Lets SwiftUI apply pending updates and lays the window out. It suspends rather than spinning the run loop,
        /// so the main queue stays free for the suites running beside it.
        func settle() async {
            await HostedSettle.wait(host: host, window: window)
        }

        /// Counts the bodies `action` evaluates once the window has settled.
        func count(_ action: () async throws -> Void) async rethrows -> Counts {
            await settle()
            SectionGridProbe.reset()
            try await action()
            await settle()
            let counts = Counts.now
            // `GRID_PROBE_PRINT=1 swift test --filter SectionGridInvalidation` prints every measurement.
            if ProcessInfo.processInfo.environment["GRID_PROBE_PRINT"] != nil {
                print("section grid probe:", counts)
            }
            return counts
        }

        struct Counts: CustomStringConvertible {
            let grids: Int
            let headerCells: Int
            let rows: Int

            @MainActor static var now: Counts {
                Counts(
                    grids: SectionGridProbe.grids, headerCells: SectionGridProbe.headerCells,
                    rows: SectionGridProbe.rows
                )
            }

            var description: String {
                "grids \(grids), header cells \(headerCells), rows \(rows)"
            }
        }

        func close() {
            window.contentView = nil
            window.close()
        }
    }
#endif
