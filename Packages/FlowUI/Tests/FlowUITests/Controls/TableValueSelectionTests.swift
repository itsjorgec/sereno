// TableValueSelectionTests — the checklist's staging rules (D-106; mockup 07 `makeChecklist`): what ticking,
// unticking, "Select all", a search and Apply produce.

import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Value checklist staging (D-106)")
struct TableValueSelectionTests {
    private static let rooms = TableValueList(
        items: [
            TableValueItem(value: "Attic", count: 5), TableValueItem(value: "Den", count: 4),
            TableValueItem(value: "Kitchen", count: 7), TableValueItem(value: nil, count: 2),
        ],
        distinctCount: 4, isCapped: false, rowCount: 18
    )

    private func menu(_ filter: RowFilter? = nil, list: TableValueList = Self.rooms) -> TableValueSelection {
        var selection = TableValueSelection(type: .text, filter: filter)
        selection.setList(list)
        return selection
    }

    @Test("everything starts ticked and Apply then adds no list filter")
    func startsAll() {
        let selection = menu()
        #expect(selection.mode == .all)
        #expect(selection.entries.allSatisfy { selection.isOn($0.value) })
        #expect(selection.allCheck == .on)
        #expect(selection.outcome == .all)
        #expect(!selection.isEmptyOutcome)
        #expect(selection.allTitle == "Select all" && selection.allSubtitle == "4 values")
        #expect(selection.allCount == 18)
    }

    @Test("unticking from everything stages is none of")
    func untickIsNoneOf() {
        var selection = menu()
        selection.toggle("Den")
        selection.toggle(nil)
        #expect(selection.mode == .except)
        #expect(selection.outcome == .noneOf(["Den", nil]))
        #expect(selection.allCheck == .mixed)
        selection.toggle("Den")
        selection.toggle(nil)
        #expect(selection.mode == .all && selection.outcome == .all, "ticking them back is everything again")
    }

    @Test("Select all off, then ticking, stages is any of")
    func clearThenTickIsAnyOf() {
        var selection = menu()
        selection.toggleAll()
        #expect(selection.allCheck == .off)
        #expect(selection.isEmptyOutcome, "nothing ticked: Apply is off")
        selection.toggle("Kitchen")
        selection.toggle("Attic")
        #expect(selection.outcome == .anyOf(["Attic", "Kitchen"]), "in list order")
        #expect(selection.allCheck == .mixed)
        selection.toggle("Den")
        selection.toggle(nil)
        #expect(selection.mode == .all, "ticking every value is everything")
    }

    @Test("unticking every value of a none-of list leaves nothing: Apply is off")
    func noneOfEverything() {
        var selection = menu()
        for key in ["Attic", "Den", "Kitchen", nil] as [String?] {
            selection.toggle(key)
        }
        #expect(selection.outcome == .noneOf(["Attic", "Den", "Kitchen", nil]))
        #expect(selection.isEmptyOutcome)
        #expect(selection.allCheck == .off)
    }

    @Test("a menu reopens on the column's list filter")
    func reopens() {
        let anyOf = menu(RowFilter(column: "room", op: .isAnyOf, values: ["Den"]))
        #expect(anyOf.mode == .only && anyOf.isOn("Den") && !anyOf.isOn("Attic"))
        let noneOf = menu(RowFilter(column: "room", op: .isNoneOf, values: ["Den"]))
        #expect(noneOf.mode == .except && !noneOf.isOn("Den") && noneOf.isOn(nil))
        #expect(noneOf.outcome == .noneOf(["Den"]))
    }

    @Test("a value the other filters removed stays listed with 0 rows while the selection names it")
    func goneValues() {
        let selection = menu(RowFilter(column: "room", op: .isAnyOf, values: ["Garage", "Den"]))
        #expect(selection.entries.last == TableValueItem(value: "Garage", count: 0))
        #expect(menu().entries.count == 4, "everything ticked: no stale entries")
    }

    @Test("a search from everything is scoped: Apply keeps only the ticked results")
    func scopedSearch() {
        var selection = menu()
        selection.setTerm("en")
        selection.setList(TableValueList(
            items: [TableValueItem(value: "Den", count: 4), TableValueItem(value: "Kitchen", count: 7)],
            distinctCount: 2, isCapped: false, rowCount: 11
        ))
        #expect(selection.isScoped)
        #expect(selection.scopeHint == "Apply keeps only the ticked results.")
        #expect(selection.allTitle == "Select all results")
        #expect(selection.allSubtitle == "2 values")
        #expect(selection.outcome == .anyOf(["Den", "Kitchen"]))
        selection.toggle("Kitchen")
        #expect(selection.outcome == .anyOf(["Den"]))
        selection.setTerm("")
        #expect(!selection.isScoped && selection.scopeHint == nil)
    }

    @Test("a search over a selection already made only helps to find values to tick")
    func searchOverSelection() {
        var selection = menu()
        selection.toggleAll()
        selection.toggle("Attic")
        selection.setTerm("ki")
        selection.setList(TableValueList(
            items: [TableValueItem(value: "Kitchen", count: 7)], distinctCount: 1, isCapped: false
        ))
        #expect(!selection.isScoped)
        selection.toggle("Kitchen")
        #expect(selection.outcome == .anyOf(["Attic", "Kitchen"]), "the earlier tick survives the search")
        selection.toggleAll()
        #expect(selection.outcome == .anyOf(["Attic"]), "Select all results unticks only the results")
    }

    @Test("ticking everything shown never stands for every value while the list is capped")
    func cappedListDoesNotCollapse() {
        var selection = menu(list: TableValueList(
            items: [TableValueItem(value: "a", count: 1), TableValueItem(value: "b", count: 1)],
            distinctCount: 900, isCapped: true, rowCount: 1200
        ))
        selection.toggleAll()
        selection.toggle("a")
        selection.toggle("b")
        #expect(selection.outcome == .anyOf(["a", "b"]))
        #expect(selection.capNote == "Showing 2 of 900 values. Search to find others.")
        #expect(selection.allSubtitle == "900 values")
    }

    @Test("the Filter editor's checklist starts empty and is a set of ticks")
    func plain() {
        var selection = TableValueSelection(type: .text, ticked: [])
        selection.setList(Self.rooms)
        #expect(selection.isEmptyOutcome && selection.allCheck == .off)
        selection.toggle("Den")
        #expect(selection.outcome == .anyOf(["Den"]))
        selection.toggleAll()
        #expect(selection.outcome == .anyOf(["Attic", "Den", "Kitchen", nil]))
        selection.toggleAll()
        #expect(selection.outcome == .anyOf([]))
        selection.setTerm("x")
        #expect(!selection.isScoped, "the editor has no scoped search")
    }

    @Test("notes: empty list, no match, a capped search; dates count days")
    func notes() {
        var selection = menu(list: .empty)
        #expect(selection.emptyNote == "No values.")
        selection.setTerm("zz")
        #expect(selection.emptyNote == "No value matches “zz”.")
        selection.setList(TableValueList(
            items: [TableValueItem(value: "a", count: 1)], distinctCount: 300, isCapped: true
        ))
        // A scoped search (it started from everything) cannot apply while capped (review finding 4), and says so.
        #expect(selection.capNote
            == "Showing 1 of 300 matching values. Type more to narrow them before you apply.")
        var days = TableValueSelection(type: .datetime, filter: nil)
        days.setList(TableValueList(
            items: [TableValueItem(value: "2026-11-06", count: 3)], distinctCount: 1, isCapped: false
        ))
        #expect(days.allSubtitle == "1 day")
    }
}
