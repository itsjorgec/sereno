// SectionGridLogicTests — the pure rules of `SectionGrid`: how columns share the width (fill, minimums, a hidden
// column, a dragged width and its reset), the keyboard (with and without the closing group), sort toggling and how
// clicks open a row.

import CoreGraphics
@testable import FlowUI
import Foundation
import Testing

@Suite("Section grid widths")
struct SectionGridWidthTests {
    private let specs = [
        SectionGridWidths.Spec(id: "name", min: 100, ideal: 200),
        SectionGridWidths.Spec(id: "kind", min: 50, ideal: 100),
        SectionGridWidths.Spec(id: "count", min: 50, ideal: 100),
    ]

    @Test("at the ideal total every column gets its ideal")
    func ideal() {
        #expect(SectionGridWidths.resolve(specs, available: 400) == [200, 100, 100])
    }

    @Test("a wider table scales the ideals to fill it")
    func fill() {
        let widths = SectionGridWidths.resolve(specs, available: 800)
        #expect(widths == [400, 200, 200])
        #expect(widths.reduce(0, +) == 800)
    }

    @Test("between the minimums and the ideals each column gives up slack in proportion")
    func shrink() {
        // Slack 200 (100 + 50 + 50); 100 short means each gives half its slack.
        #expect(SectionGridWidths.resolve(specs, available: 300) == [150, 75, 75])
    }

    @Test("below the minimums every column stays at its minimum (the table scrolls sideways)")
    func minimums() {
        let widths = SectionGridWidths.resolve(specs, available: 120)
        #expect(widths == [100, 50, 50])
        #expect(widths.reduce(0, +) > 120)
    }

    @Test("a hidden column leaves its width to the others")
    func hidden() {
        let visible = specs.filter { $0.id != "kind" }
        let widths = SectionGridWidths.resolve(visible, available: 600)
        #expect(widths == [400, 200])
    }

    @Test("a dragged column keeps its width and the others flex around it; reset gives it back")
    func resizeAndReset() {
        let dragged = SectionGridWidths.resolve(specs, available: 800, overrides: ["name": 300])
        #expect(dragged[0] == 300)
        #expect(dragged[1] == 250 && dragged[2] == 250, "the others fill the rest in proportion: \(dragged)")
        #expect(SectionGridWidths.resolve(specs, available: 800, overrides: [:]) == [400, 200, 200])
    }

    @Test("a drag never goes below the column's minimum")
    func dragFloor() {
        #expect(SectionGridWidths.dragged(specs[0], to: 20) == 100)
        #expect(SectionGridWidths.resolve(specs, available: 400, overrides: ["name": 10])[0] == 100)
    }

    @Test("when every column was dragged the last fills a wider table")
    func allDragged() {
        let widths = SectionGridWidths.resolve(
            specs, available: 600, overrides: ["name": 200, "kind": 100, "count": 100]
        )
        #expect(widths == [200, 100, 300])
    }

    @Test("the layout takes the row chrome off the table width and marks the ends")
    func layout() {
        let layout = SectionGridColumnLayout.layout(
            specs, alignments: [.leading, .leading, .numeric],
            tableWidth: 400 + SectionGridWidths.chromeWidth, overrides: [:]
        )
        #expect(layout.map(\.width) == [200, 100, 100])
        #expect(layout.first?.isFirst == true && layout.last?.isLast == true)
        #expect(layout.last?.alignment == .numeric)
    }
}

@Suite("Section grid keyboard")
struct SectionGridKeyTests {
    private typealias Stop = SectionGridStop<Int>
    private let main = [1, 2, 3]

    private func command(
        _ key: SectionGridKey, at current: Stop?, group: [Int]? = nil, expanded: Bool = false
    ) -> SectionGridCommand<Int>? {
        let stops = SectionGridKeys.stops(main: main, groupRows: group, groupExpanded: expanded)
        return SectionGridKeys.command(
            key, current: current, stops: stops, groupRows: group.map(Set.init), groupExpanded: expanded
        )
    }

    @Test("stops: rows, then the group's header, then its rows while open")
    func stops() {
        #expect(SectionGridKeys.stops(main: main, groupRows: nil, groupExpanded: false) == main.map(Stop.row))
        #expect(SectionGridKeys.stops(main: main, groupRows: [7], groupExpanded: false)
            == [.row(1), .row(2), .row(3), .groupHeader])
        #expect(SectionGridKeys.stops(main: main, groupRows: [7], groupExpanded: true)
            == [.row(1), .row(2), .row(3), .groupHeader, .row(7)])
    }

    @Test("↓ and ↑ move one row; with nothing selected ↓ takes the first and ↑ the last; the ends stop")
    func upDown() {
        #expect(command(.down, at: nil) == .select(.row(1)))
        #expect(command(.up, at: nil) == .select(.row(3)))
        #expect(command(.down, at: .row(1)) == .select(.row(2)))
        #expect(command(.up, at: .row(2)) == .select(.row(1)))
        #expect(command(.down, at: .row(3)) == nil)
        #expect(command(.up, at: .row(1)) == nil)
    }

    @Test("the group's header is a stop, and its rows only while it is open")
    func groupStop() {
        #expect(command(.down, at: .row(3), group: [7, 8]) == .select(.groupHeader))
        #expect(command(.down, at: .groupHeader, group: [7, 8]) == nil)
        #expect(command(.down, at: .groupHeader, group: [7, 8], expanded: true) == .select(.row(7)))
        #expect(command(.up, at: .row(7), group: [7, 8], expanded: true) == .select(.groupHeader))
    }

    @Test("→ opens and ← closes the group; ← on a row inside it goes to its header")
    func disclosure() {
        #expect(command(.right, at: .groupHeader, group: [7]) == .setGroupExpanded(true))
        #expect(command(.right, at: .groupHeader, group: [7], expanded: true) == nil)
        #expect(command(.left, at: .groupHeader, group: [7], expanded: true) == .setGroupExpanded(false))
        #expect(command(.left, at: .groupHeader, group: [7]) == nil)
        #expect(command(.left, at: .row(7), group: [7], expanded: true) == .select(.groupHeader))
        #expect(command(.left, at: .row(1), group: [7]) == nil)
        #expect(command(.right, at: .row(1), group: [7]) == nil)
    }

    @Test("↩ opens a row and toggles the group; Space toggles the group only")
    func returnAndSpace() {
        #expect(command(.returnKey, at: .row(2)) == .open(2))
        #expect(command(.returnKey, at: nil) == nil)
        #expect(command(.returnKey, at: .groupHeader, group: [7]) == .setGroupExpanded(true))
        #expect(command(.returnKey, at: .groupHeader, group: [7], expanded: true) == .setGroupExpanded(false))
        #expect(command(.space, at: .groupHeader, group: [7]) == .setGroupExpanded(true))
        #expect(command(.space, at: .row(2)) == nil)
    }

    @Test("Home and End jump to the first and last stop")
    func homeEnd() {
        #expect(command(.home, at: .row(3)) == .select(.row(1)))
        #expect(command(.end, at: .row(1)) == .select(.row(3)))
        #expect(command(.home, at: .row(1)) == nil)
        #expect(command(.end, at: .row(2), group: [7]) == .select(.groupHeader))
        #expect(command(.end, at: nil, group: [7], expanded: true) == .select(.row(7)))
    }

    @Test("an empty table takes no key")
    func empty() {
        #expect(SectionGridKeys.command(.down, current: nil, stops: [Stop]()) == nil)
    }
}

@Suite("Section grid sort and activation")
struct SectionGridSortActivationTests {
    @Test("a header click sorts ascending first; again reverses; another column starts ascending")
    func toggling() {
        let sort = SectionGridSort(column: "name")
        #expect(sort.toggled(by: "name") == SectionGridSort(column: "name", ascending: false))
        #expect(sort.toggled(by: "name").toggled(by: "name") == sort)
        #expect(SectionGridSort(column: "name", ascending: false).toggled(by: "kind")
            == SectionGridSort(column: "kind", ascending: true))
    }

    @Test("single-click activation opens on every click")
    func singleClick() {
        var tracker = SectionGridClickTracker<Int>(interval: 0.5)
        #expect(tracker.click(1, at: 10, activation: .singleClick) == .selectAndOpen)
        #expect(tracker.click(2, at: 10.1, activation: .singleClick) == .selectAndOpen)
    }

    @Test("double-click activation: a second click on the same row in time opens; a third starts over")
    func doubleClick() {
        var tracker = SectionGridClickTracker<Int>(interval: 0.5)
        #expect(tracker.click(1, at: 10, activation: .doubleClick) == .select)
        #expect(tracker.click(1, at: 10.3, activation: .doubleClick) == .selectAndOpen)
        #expect(tracker.click(1, at: 10.4, activation: .doubleClick) == .select)
    }

    @Test("double-click activation: too slow, or on another row, only selects")
    func notADoubleClick() {
        var tracker = SectionGridClickTracker<Int>(interval: 0.5)
        #expect(tracker.click(1, at: 10, activation: .doubleClick) == .select)
        #expect(tracker.click(1, at: 11, activation: .doubleClick) == .select)
        #expect(tracker.click(2, at: 11.2, activation: .doubleClick) == .select)
        #expect(tracker.click(2, at: 11.3, activation: .doubleClick) == .selectAndOpen)
    }
}
