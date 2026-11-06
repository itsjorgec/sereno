// TableHeaderMenuReviewTests — the fixes from the independent review of D-106 (2026-11-06), one test per finding,
// built from the reviewer's probes: the Data grid's keys stand down while a header menu is open (1), Apply waits for
// the answer to the current search (2), a capped scoped search cannot apply (4), a capped list lists no "gone" values
// and "Select all" says what it knows (8), counted registrations (12), the Filter editor drops what a new operator
// does not take (14) and the value list's failure in product words (16).

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import SwiftUI
import Testing

@Suite("Header menu review fixes (D-106)")
@MainActor
struct TableHeaderMenuReviewTests {
    private static let room = TableFilterColumn(id: "room", title: "Room", type: .text)

    private static func values(_ count: Int, rows: Int = 1) -> [TableValueItem] {
        (0 ..< count).map { TableValueItem(value: String(format: "v%03d", $0), count: rows) }
    }

    // MARK: 1. Data grid keys while a header menu is open

    @Test("the grid's keys are live only with a table open, no field editing, no sheet and no header menu open")
    func gridKeysRule() {
        #expect(DataKeyCommands.areLive(
            hasOpenTable: true,
            isEditingText: false,
            hasSheet: false,
            isHeaderMenuOpen: false
        ))
        #expect(!DataKeyCommands.areLive(
            hasOpenTable: true,
            isEditingText: false,
            hasSheet: false,
            isHeaderMenuOpen: true
        ))
        #expect(!DataKeyCommands.areLive(
            hasOpenTable: true,
            isEditingText: true,
            hasSheet: false,
            isHeaderMenuOpen: false
        ))
        #expect(!DataKeyCommands.areLive(
            hasOpenTable: true,
            isEditingText: false,
            hasSheet: true,
            isHeaderMenuOpen: false
        ))
        #expect(!DataKeyCommands.areLive(
            hasOpenTable: false,
            isEditingText: false,
            hasSheet: false,
            isHeaderMenuOpen: false
        ))
    }

    @Test("rows selected, caret in Search rows, a header menu opens and the search loses focus: ⌫ and ↩ stay off")
    func gridKeysWhileMenuOpen() async throws {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        let model = try DataModel(
            runtime: nil, tables: database.userTables, deviceLog: DeviceLogRepository(database: database),
            defaults: UITest.defaults(), now: { Date() }
        )
        await model.start()
        await model.open("readings")
        model.selection = Set(model.page?.rows.prefix(2).map(\.id) ?? [])
        #expect(model.selection.count == 2)
        #expect(DataKeyCommands.areLive(model))
        model.isEditingText = true // the caret in "Search rows"
        model.headerMenus.register("room")
        model.headerMenus.present(TableHeaderMenuCenter.Presentation(
            columnID: "room", button: .zero, column: .zero, tableLeadingEdge: nil, content: AnyView(EmptyView())
        ))
        model.isEditingText = false // "Search rows" blurs as the menu's search takes the keyboard
        #expect(!DataKeyCommands.areLive(model), "⌫ in Search values must not ask to delete rows")
        model.headerMenus.dismiss()
        #expect(DataKeyCommands.areLive(model), "the menu closed: the grid's keys are back")
    }

    // MARK: 2. Apply during the search debounce

    @Test("review P1: Apply before the answer to a scoped search waits for it, then applies what was typed")
    func applyWaitsForTheAnswer() {
        var state = TableHeaderMenuState(column: Self.room, filters: [], canSort: true)
        let first = state.valueQuery(tableFilters: [])
        state.receive(
            TableValueList(items: Self.values(200), distinctCount: 500, isCapped: true, rowCount: 500), for: first,
            tableFilters: []
        )
        state.setTerm("kitchen")
        #expect(state.isAwaitingList)
        #expect(state.apply() == .none, "the list shown answers the empty search, not “kitchen”")
        #expect(state.selection.scopeHint == "Searching…")
        #expect(state.canApply, "Apply stays on: it waits")
        let requested = state.requestApply()
        #expect(requested == .none)
        #expect(state.isApplyDeferred)
        // A late answer to the earlier question changes nothing.
        let tookLate = state.receive(
            TableValueList(items: Self.values(3), distinctCount: 3, isCapped: false), for: first, tableFilters: []
        )
        #expect(!tookLate)
        let early = state.takeDeferredApply()
        #expect(early == .none)
        let kitchen = state.valueQuery(tableFilters: [])
        let answer = [TableValueItem(value: "kitchen", count: 4), TableValueItem(value: "kitchenette", count: 1)]
        let tookAnswer = state.receive(
            TableValueList(items: answer, distinctCount: 2, isCapped: false, rowCount: 5), for: kitchen,
            tableFilters: []
        )
        #expect(tookAnswer)
        #expect(state.selection.scopeHint == "Apply keeps only the ticked results.")
        guard case let .apply(filters) = state.takeDeferredApply() else {
            Issue.record("the deferred Apply did not fire")
            return
        }
        #expect(filters.map(\.op) == [.isAnyOf])
        #expect(filters.first?.values == ["kitchen", "kitchenette"])
        #expect(!state.isApplyDeferred)
    }

    @Test("typing again withdraws a deferred Apply; ↩ waits the same way")
    func typingWithdrawsDeferredApply() {
        var state = TableHeaderMenuState(column: Self.room, filters: [], canSort: true)
        state.setTerm("kit")
        let submitted = state.submit()
        #expect(submitted == .none && state.isApplyDeferred, "↩ in Search values waits like Apply")
        state.setTerm("kitc")
        #expect(!state.isApplyDeferred)
        state.receive(
            TableValueList(items: [TableValueItem(value: "kitchen", count: 1)], distinctCount: 1, isCapped: false),
            for: state.valueQuery(tableFilters: []), tableFilters: []
        )
        let deferred = state.takeDeferredApply()
        #expect(deferred == .none, "nothing was waiting")
        #expect(state.apply() == .apply([RowFilter(
            id: state.appliedFilters[0].id, column: "room", op: .isAnyOf, values: ["kitchen"]
        )]))
    }

    @Test("a search over a selection already made applies at once (its outcome does not hang on the list)")
    func unscopedSearchDoesNotWait() {
        let filter = RowFilter(column: "room", op: .isAnyOf, values: ["den"])
        var state = TableHeaderMenuState(column: Self.room, filters: [filter], canSort: true)
        state.setTerm("kit")
        #expect(!state.isAwaitingList)
        let action = state.requestApply()
        #expect(action == .apply([filter]))
    }

    // MARK: 4. A capped scoped search

    @Test("review P3: a scoped search whose answer is capped cannot apply, and says why")
    func cappedScopedSearch() {
        var state = TableHeaderMenuState(column: Self.room, filters: [], canSort: true)
        state.setTerm("v")
        state.receive(
            TableValueList(items: Self.values(200), distinctCount: 250, isCapped: true, rowCount: 250),
            for: state.valueQuery(tableFilters: []), tableFilters: []
        )
        #expect(!state.canApply)
        let requested = state.requestApply()
        #expect(state.apply() == .none && requested == .none)
        #expect(state.applyHelp == "Type more to narrow the list")
        #expect(state.selection.capNote
            == "Showing 200 of 250 matching values. Type more to narrow them before you apply.")
        // Narrowed under the cap: Apply keeps the ticked results.
        state.setTerm("v1")
        state.receive(
            TableValueList(items: Array(Self.values(200)[100 ..< 200]), distinctCount: 100, isCapped: false),
            for: state.valueQuery(tableFilters: []), tableFilters: []
        )
        #expect(state.canApply)
        guard case let .apply(filters) = state.apply() else {
            Issue.record("no Apply")
            return
        }
        #expect(filters.first?.values.count == 100)
    }

    // MARK: 8. Capped lists

    @Test("review P2: a capped list never lists the selection's other values as 0 rows; Select all says mixed")
    func cappedListWithAnyOf() {
        let chosen: [String?] = (0 ..< 300).map { String(format: "v%03d", $0) }
        let filter = RowFilter(column: "room", op: .isAnyOf, values: chosen)
        var state = TableHeaderMenuState(column: Self.room, filters: [filter], canSort: true)
        state.receive(
            TableValueList(items: Self.values(200, rows: 7), distinctCount: 500, isCapped: true, rowCount: 3500),
            for: state.valueQuery(tableFilters: [filter]), tableFilters: [filter]
        )
        #expect(state.selection.entries.count == 200)
        #expect(state.selection.entries.allSatisfy { $0.count == 7 }, "every row is a listed value, none a 0-row one")
        #expect(state.selection.allCheck == .mixed, "values past the cap are not all ticked")
        state.selection.toggle("v005")
        #expect(state.appliedFilters.first?.values.count == 299, "the ticks past the cap are kept")
    }

    @Test("Select all over a capped list: off only for an empty any-of; none-of is mixed; a whole list as before")
    func cappedSelectAll() {
        var selection = TableValueSelection(type: .text, filter: nil)
        selection.setList(TableValueList(items: Self.values(200), distinctCount: 500, isCapped: true))
        #expect(selection.allCheck == .on, "everything")
        selection.toggleAll()
        #expect(selection.allCheck == .off, "nothing ticked")
        selection.toggle("v001")
        #expect(selection.allCheck == .mixed)
        var except = TableValueSelection(
            type: .text, filter: RowFilter(column: "room", op: .isNoneOf, values: ["v450"])
        )
        except.setList(TableValueList(items: Self.values(200), distinctCount: 500, isCapped: true))
        #expect(except.allCheck == .mixed, "v450, past the cap, is unticked")
        // A whole list still lists a gone value with 0 rows.
        var whole = TableValueSelection(
            type: .text, filter: RowFilter(column: "room", op: .isAnyOf, values: ["v001", "attic"])
        )
        whole.setList(TableValueList(items: Self.values(3), distinctCount: 3, isCapped: false))
        #expect(whole.entries.last == TableValueItem(value: "attic", count: 0))
    }

    // MARK: 12. Counted registrations

    @Test("a rebuilt header's old button leaving does not unregister the column its new button shows")
    func countedRegistrations() {
        let center = TableHeaderMenuCenter()
        center.register("room") // the new button
        center.register("room") // the old one, still there
        center.unregister("room") // the old one leaves
        #expect(center.requestOpen("room"), "the chip still reopens the Room menu")
        center.clearRequest()
        center.unregister("room")
        #expect(!center.requestOpen("room"))
    }

    @Test("a menu whose column leaves the table closes; a rebuild within a turn keeps it open")
    func columnLeaving() async {
        let center = TableHeaderMenuCenter()
        func open(_ column: String) {
            center.present(TableHeaderMenuCenter.Presentation(
                columnID: column, button: .zero, column: .zero, tableLeadingEdge: nil, content: AnyView(EmptyView())
            ))
        }
        center.register("room")
        open("room")
        center.unregister("room")
        center.register("room") // rebuilt before the turn ends
        await Task.yield()
        center.closeIfGone("room")
        #expect(center.openColumn == "room")
        center.unregister("room")
        var closed = false
        for _ in 0 ..< 250 where !closed {
            await Task.yield()
            closed = center.openColumn == nil
            if !closed {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        #expect(closed, "the Room column left: its menu closed")
    }

    @Test("each presentation has its own identity (a menu opened over another starts afresh)")
    func presentationIdentity() {
        let first = TableHeaderMenuCenter.Presentation(
            columnID: "a", button: .zero, column: .zero, tableLeadingEdge: nil, content: AnyView(EmptyView())
        )
        let second = TableHeaderMenuCenter.Presentation(
            columnID: "b", button: .zero, column: .zero, tableLeadingEdge: nil, content: AnyView(EmptyView())
        )
        #expect(first.id != second.id)
    }

    // MARK: 14. The Filter editor's operator change

    @Test("switching an is-any-of filter to is drops its list; switching back drops the typed value")
    func editorOperatorChange() {
        let list = RowFilter(column: "room", op: .isAnyOf, values: ["den", nil])
        let plain = TableFilterEditor.changing(list, to: .equals)
        #expect(plain.op == .equals && plain.values.isEmpty && plain.id == list.id)
        var typed = plain
        typed.value = "den"
        typed.secondValue = "x"
        let back = TableFilterEditor.changing(typed, to: .isNoneOf)
        #expect(back.op == .isNoneOf && back.value.isEmpty && back.secondValue.isEmpty)
        let between = TableFilterEditor.changing(typed, to: .between)
        #expect(between.value == "den", "a plain operator keeps the typed value")
    }

    // MARK: 16. The failure in product words

    @Test("a value list that cannot be read says so in product words, without the raw error")
    func failureWording() async throws {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        let model = try DataModel(
            runtime: nil, tables: database.userTables, deviceLog: DeviceLogRepository(database: database),
            defaults: UITest.defaults(), now: { Date() }
        )
        await model.start()
        await model.open("readings")
        let list = await model.valueList(TableValueQuery(column: "no_such_column"))
        #expect(list.failure == "Could not list this column’s values.")
    }
}
