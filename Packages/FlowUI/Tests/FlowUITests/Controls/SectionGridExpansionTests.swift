// SectionGridExpansionTests — per-row expansion in `SectionGrid` (D-135), the pure parts: the stops an open row adds,
// what → ← ↩ Space do on an expandable row and on a nested row, and the nested table's column widths.

@testable import FlowUI
import Foundation
import Testing

@Suite("Section grid per-row expansion (D-135)")
struct SectionGridExpansionTests {
    private typealias Stop = SectionGridStop<Int>
    private let main = [1, 2, 3]

    private func command(
        _ key: SectionGridKey, at current: Stop?, open: Set<Int> = [], details: [Int: [String]] = [:],
        group: [Int]? = nil, groupExpanded: Bool = false
    ) -> SectionGridCommand<Int>? {
        let shown = details.filter { open.contains($0.key) }
        let stops = SectionGridKeys.stops(
            main: main, groupRows: group, groupExpanded: groupExpanded, details: shown
        )
        return SectionGridKeys.command(
            key, current: current, stops: stops, groupRows: group.map(Set.init), groupExpanded: groupExpanded,
            expansion: SectionGridExpansionState(expandable: Set(main + (group ?? [])), expanded: open)
        )
    }

    @Test("an open row's nested rows are stops right under it, before the next row and the group")
    func stops() {
        #expect(SectionGridKeys.stops(main: main, groupRows: [7], groupExpanded: true, details: [2: ["a", "b"]])
            == [.row(1), .row(2), .detail(2, "a"), .detail(2, "b"), .row(3), .groupHeader, .row(7)])
        #expect(
            SectionGridKeys.stops(main: [1], groupRows: [7], groupExpanded: true, details: [7: ["x"]])
                == [.row(1), .groupHeader, .row(7), .detail(7, "x")],
            "a group row opens too"
        )
    }

    @Test("↓ and ↑ walk through the nested rows like any row")
    func upDown() {
        let details = [1: ["a", "b"]]
        #expect(command(.down, at: .row(1), open: [1], details: details) == .select(.detail(1, "a")))
        #expect(command(.down, at: .detail(1, "a"), open: [1], details: details) == .select(.detail(1, "b")))
        #expect(command(.down, at: .detail(1, "b"), open: [1], details: details) == .select(.row(2)))
        #expect(command(.up, at: .row(2), open: [1], details: details) == .select(.detail(1, "b")))
        #expect(command(.down, at: .row(1), details: details) == .select(.row(2)), "closed: nothing nested")
        #expect(command(.end, at: .row(1), open: [3], details: [3: ["z"]]) == .select(.detail(3, "z")))
    }

    @Test("→ opens and ← closes an expandable row; → on an open row and ← on a closed one do nothing")
    func rightLeft() {
        #expect(command(.right, at: .row(2)) == .setExpanded(2, true))
        #expect(command(.right, at: .row(2), open: [2]) == nil)
        #expect(command(.left, at: .row(2), open: [2]) == .setExpanded(2, false))
        #expect(command(.left, at: .row(2)) == nil)
    }

    @Test("← on a nested row goes to its row; ↩ opens the nested row; Space does nothing there")
    func onNestedRow() {
        let details = [2: ["a"]]
        #expect(command(.left, at: .detail(2, "a"), open: [2], details: details) == .select(.row(2)))
        #expect(command(.returnKey, at: .detail(2, "a"), open: [2], details: details) == .openDetail(2, "a"))
        #expect(command(.space, at: .detail(2, "a"), open: [2], details: details) == nil)
        #expect(command(.right, at: .detail(2, "a"), open: [2], details: details) == nil)
    }

    @Test("↩ still opens the row and Space keeps its meaning; the group header's keys are unchanged")
    func keepsTheRest() {
        #expect(command(.returnKey, at: .row(2), open: [2]) == .open(2))
        #expect(command(.space, at: .row(2)) == nil)
        #expect(command(.space, at: .groupHeader, group: [7]) == .setGroupExpanded(true))
        #expect(command(.right, at: .groupHeader, group: [7]) == .setGroupExpanded(true))
        #expect(
            command(.left, at: .row(7), group: [7], groupExpanded: true) == .select(.groupHeader),
            "a closed group row: ← still goes to the group's header"
        )
        #expect(
            command(.left, at: .row(7), open: [7], group: [7], groupExpanded: true) == .setExpanded(7, false),
            "an open group row closes first"
        )
    }

    @Test("a nested row not shown takes no key")
    func staleNestedRow() {
        #expect(command(.returnKey, at: .detail(2, "a"), details: [2: ["a"]]) == nil)
    }

    @Test("nested widths: fixed columns keep theirs, the flexible one takes the rest after the indent, never below min")
    func widths() {
        let columns = [
            SectionGridDetail.Column(id: "a", title: "A", width: 200),
            SectionGridDetail.Column(id: "b", title: "B", width: 140),
            SectionGridDetail.Column(id: "c", title: "C", width: nil, minWidth: 120),
        ]
        #expect(SectionGridDetail.widths(columns, tableWidth: 800, indent: 16) == [200, 140, 444])
        #expect(SectionGridDetail.widths(columns, tableWidth: 400, indent: 16) == [200, 140, 120])
    }
}
