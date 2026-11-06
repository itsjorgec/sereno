// DevicesTableHostedTests — the real `DevicesTable` on `SectionGrid` over 60 devices (and three "Other accessories")
// in an offscreen `NSHostingView` (the `SectionGridHarness` approach), counting the grid, header-cell, row and Last
// seen bodies a reading, the clock, a sort, a hover, a selection and the closing group evaluate. Bounds are counts with
// headroom where layout may legitimately vary, never times.

#if canImport(AppKit) && DEBUG
    import AppKit
    import DeviceKit
    import FlowEngine
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    @MainActor
    final class DevicesTableHarness {
        let model: DevicesModel
        let clock = DevicesTableTests.Clock()
        let hover = SectionGridHeaderHover()
        let window: NSWindow
        let host: NSHostingView<DevicesTable>

        init(count: Int = 60, others: Int = 3, size: CGSize = CGSize(width: 1300, height: 760)) async {
            let devices = (0 ..< count).map(Self.device) + (0 ..< others).map(Self.other)
            model = DevicesTableTests.model(devices, clock: clock)
            host = NSHostingView(rootView: DevicesTable(devices: model, hover: hover))
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            await settle()
        }

        static func id(_ index: Int) -> DeviceID {
            DeviceID(backend: "homekit", accessory: "T\(index)", service: "S\(index)")
        }

        static func device(_ index: Int) -> Device {
            let rooms = ["Kitchen", "Living Room", "Bedroom", "Hall", "Office"]
            return Device(
                id: id(index), backend: "homekit", name: String(format: "Lamp %02d", index),
                room: rooms[index % rooms.count], type: .light, capabilities: [.onOff, .brightness, .battery],
                reachable: index % 7 != 0, lastSeen: Date(timeIntervalSince1970: 9000 - Double(index)),
                state: ["on_off": .bool(index % 2 == 0), "brightness": .number(Double(index)), "battery": 80]
            )
        }

        static func other(_ index: Int) -> Device {
            Device(
                id: id(1000 + index), backend: "homekit", name: "Bridge \(index)", room: "Hall", type: .unknown,
                capabilities: [.custom("66")], reachable: true, lastSeen: Date(timeIntervalSince1970: 8000),
                state: ["custom(66)": 3]
            )
        }

        /// Lets SwiftUI apply pending updates: at least four passes, then until three passes in a row evaluate no body
        /// (bounded at about 2 s), so a loaded machine running other suites beside this one does not split one
        /// update across two measurements.
        func settle() async {
            var quiet = 0
            for pass in 0 ..< 100 {
                let before = SectionGridProbe.grids + SectionGridProbe.headerCells + SectionGridProbe.rows
                    + DevicesTableProbe.lastSeenCells
                try? await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                let after = SectionGridProbe.grids + SectionGridProbe.headerCells + SectionGridProbe.rows
                    + DevicesTableProbe.lastSeenCells
                quiet = after == before ? quiet + 1 : 0
                if pass >= 3, quiet >= 3 {
                    return
                }
            }
        }

        struct Counts: CustomStringConvertible {
            let grids: Int
            let headerCells: Int
            let rows: Int
            let lastSeenCells: Int

            var description: String {
                "grids \(grids), header cells \(headerCells), rows \(rows), last seen cells \(lastSeenCells)"
            }
        }

        func count(_ action: () -> Void) async -> Counts {
            await settle()
            SectionGridProbe.reset()
            DevicesTableProbe.reset()
            action()
            await settle()
            let counts = Counts(
                grids: SectionGridProbe.grids, headerCells: SectionGridProbe.headerCells, rows: SectionGridProbe.rows,
                lastSeenCells: DevicesTableProbe.lastSeenCells
            )
            // `GRID_PROBE_PRINT=1 swift test --filter DevicesTableHosted` prints every measurement.
            if ProcessInfo.processInfo.environment["GRID_PROBE_PRINT"] != nil {
                print("devices table probe:", counts)
            }
            return counts
        }

        func close() {
            window.contentView = nil
            window.close()
        }
    }

    /// Part of the serialized section-grid suite: every hosted grid test counts bodies through the one global
    /// `SectionGridProbe`, so they must not run beside each other.
    extension SectionGridInvalidationTests {
        private func devicesHarness() async -> DevicesTableHarness {
            SectionGridProbe.reset()
            DevicesTableProbe.reset()
            return await DevicesTableHarness()
        }

        @Test("Devices: the first layout builds about a screenful of rows")
        func devicesFirstLayout() async {
            let harness = await devicesHarness()
            defer { harness.close() }
            #expect(SectionGridProbe.rows > 0 && SectionGridProbe.rows < 60, "a 760 pt window shows about 26 rows")
            #expect(harness.model.tableWidth > 0, "the table reports its width")
        }

        @Test("Devices: a reading changing redraws that device's row only")
        func devicesOneReading() async {
            let harness = await devicesHarness()
            defer { harness.close() }
            let counts = await harness.count {
                harness.model.handle(.stateChanged(
                    device: DevicesTableHarness.id(2), capability: .brightness, value: 99, previous: 2,
                    at: Date(timeIntervalSince1970: 9500)
                ))
            }
            #expect(counts.rows == 1, "\(counts)")
            #expect(counts.lastSeenCells <= 1, "its own Last seen cell at most: \(counts)")
        }

        @Test("Devices: the clock tick redraws the visible Last seen cells, no row")
        func devicesClockTick() async {
            let harness = await devicesHarness()
            defer { harness.close() }
            let counts = await harness.count {
                harness.clock.now += 120
                harness.model.tick()
            }
            #expect(counts.rows == 0, "\(counts)")
            #expect(counts.lastSeenCells >= 20 && counts.lastSeenCells < 60, "the visible ones: \(counts)")
            #expect(counts.grids <= 1, "the listing reads the clock for date filters: \(counts)")
        }

        @Test("Devices: a sort change moves the rows on screen without redrawing them")
        func devicesSortChangeInView() async {
            let harness = await devicesHarness()
            defer { harness.close() }
            // The twelve Hall lamps and the group: every row is on screen before and after.
            harness.model.searchText = "Hall"
            let counts = await harness.count { harness.model.toggleSort(.name) }
            #expect(counts.grids == 1 && counts.headerCells >= 1, "\(counts)")
            #expect(counts.rows == 0, "rows move, none redraws: \(counts)")
        }

        @Test("Devices: a sort change over 60 builds only the rows it brings into view")
        func devicesSortChangeScrolled() async {
            let harness = await devicesHarness()
            defer { harness.close() }
            let counts = await harness.count { harness.model.toggleSort(.name) }
            #expect(counts.grids == 1, "\(counts)")
            #expect(counts.rows < 60, "the new screenful, not the list: \(counts)")
            #expect(counts.lastSeenCells == counts.rows, "each built row once: \(counts)")
        }

        @Test("Devices: a header hover redraws the header cell only")
        func devicesHeaderHover() async {
            let harness = await devicesHarness()
            defer { harness.close() }
            let counts = await harness.count { harness.hover.pointer(true, over: "room") }
            #expect(counts.grids == 0 && counts.rows == 0 && counts.lastSeenCells == 0, "\(counts)")
            #expect(counts.headerCells <= 1, "\(counts)")
        }

        @Test("Devices: a selection change redraws the rows whose selection changed")
        func devicesSelection() async {
            let harness = await devicesHarness()
            defer { harness.close() }
            let first = await harness.count { harness.model.selectedID = DevicesTableHarness.id(4) }
            #expect(first.rows == 1, "\(first)")
            let second = await harness.count { harness.model.selectedID = DevicesTableHarness.id(5) }
            #expect(second.rows >= 1 && second.rows <= 2, "\(second)")
        }

        @Test("Devices: opening the closing group builds its header and its rows only")
        func devicesGroup() async {
            let harness = await devicesHarness()
            defer { harness.close() }
            // Scroll is at the top; bring the group into view by narrowing to the Hall devices.
            harness.model.searchText = "Hall"
            harness.model.otherAccessoriesExpanded = false
            let opened = await harness.count { harness.model.otherAccessoriesExpanded = true }
            #expect(opened.rows == 4, "the header (its chevron turns) and the three rows: \(opened)")
        }
    }
#endif
