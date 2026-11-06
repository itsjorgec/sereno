// SectionGridInvalidationTests — how much of a hosted 500-row `SectionGrid` a header hover, a selection, one row's
// value, a column resize and the closing group evaluate, counted in view bodies (`SectionGridProbe`). Bounds are
// counts with headroom where layout may legitimately vary, never times.

#if canImport(AppKit) && DEBUG
    @testable import FlowUI
    import Foundation
    import Testing

    @Suite("Section grid invalidation (500 rows)", .serialized, .timeLimit(.minutes(2)))
    @MainActor
    struct SectionGridInvalidationTests {
        private func harness(groupCount: Int? = nil, rowCount: Int = 500) async -> SectionGridHarness {
            SectionGridProbe.reset()
            return await SectionGridHarness(rowCount: rowCount, groupCount: groupCount)
        }

        @Test("the first layout builds about a screenful of rows, not the list")
        func firstLayoutIsLazy() async {
            let harness = await harness()
            defer { harness.close() }
            let built = SectionGridHarness.Counts.now
            #expect(built.rows > 0, "the grid drew rows: \(built)")
            #expect(built.rows < 80, "a 760 pt window shows about 26 of 500 rows: \(built)")
        }

        @Test("a header hover redraws the header cell only, no row and not the grid")
        func headerHover() async {
            let harness = await harness()
            defer { harness.close() }
            let counts = await harness.count { harness.hover.pointer(true, over: "room") }
            #expect(counts.grids == 0 && counts.rows == 0, "\(counts)")
            #expect(counts.headerCells == 1, "the hovered cell: \(counts)")
            let moved = await harness.count {
                harness.hover.pointer(false, over: "room")
                harness.hover.pointer(true, over: "value")
            }
            #expect(moved.grids == 0 && moved.rows == 0, "\(moved)")
            #expect(moved.headerCells == 2, "the cell left and the cell entered: \(moved)")
        }

        @Test("a selection change redraws the rows whose selection changed")
        func selection() async {
            let harness = await harness()
            defer { harness.close() }
            let first = await harness.count { harness.model.selection = 5 }
            #expect(first.rows == 1, "\(first)")
            let second = await harness.count { harness.model.selection = 6 }
            #expect(second.rows >= 1 && second.rows <= 2, "\(second)")
        }

        @Test("one row's value changing redraws that row only")
        func oneValue() async {
            let harness = await harness()
            defer { harness.close() }
            let counts = await harness.count { harness.model.rows[3].value = 99 }
            #expect(counts.rows == 1, "\(counts)")
        }

        @Test("a resize tick redraws every visible row, and only those")
        func resize() async {
            let harness = await harness()
            defer { harness.close() }
            let counts = await harness.count { harness.model.widths["name"] = 320 }
            #expect(counts.rows >= 20, "every visible row lays out again: \(counts)")
            #expect(counts.rows < 80, "but not the list: \(counts)")
            #expect(counts.headerCells >= 3, "\(counts)")
            let reset = await harness.count { harness.model.widths["name"] = nil }
            #expect(reset.rows >= 20 && reset.rows < 80, "\(reset)")
        }

        @Test("a sort change redraws the header's chevron, no row whose inputs did not change")
        func sortChange() async {
            let harness = await harness()
            defer { harness.close() }
            let counts = await harness.count { harness.model.sort = harness.model.sort.toggled(by: "name") }
            #expect(counts.grids == 1 && counts.headerCells >= 1, "\(counts)")
            #expect(counts.rows == 0, "\(counts)")
        }

        @Test("a collapsed group builds its header only; opening it builds its rows")
        func group() async {
            let harness = await harness(groupCount: 2, rowCount: 3)
            defer { harness.close() }
            let built = SectionGridHarness.Counts.now
            #expect(built.rows >= 4, "three rows and the group header: \(built)")
            let opened = await harness.count { harness.model.groupExpanded = true }
            #expect(opened.rows == 3, "the header (its chevron turns) and the two rows: \(opened)")
            let selected = await harness.count { harness.model.selection = 10001 }
            #expect(selected.rows == 1, "\(selected)")
        }
    }
#endif
