// NavigationHistoryTests — the Back / Forward list as a value (D-101): append and clear Forward, the same place
// updated in place, a sibling device replaced, the 50-entry cap, back / forward skipping and dropping gone places,
// and the purge keeping the shown entry.

import DeviceKit
import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Navigation history (D-101)")
struct NavigationHistoryTests {
    private let lamp = NavigationPlace.device(DeviceID(backend: "homekit", accessory: "A1", service: "S1"))
    private let motion = NavigationPlace.device(DeviceID(backend: "homekit", accessory: "A2", service: "S2"))

    private func table(_ name: String, filters: [String] = []) -> NavigationPlace {
        .dataTable(DataPlace(
            table: name,
            filters: filters.map { DataFilterPreset(RowFilter(column: "capability", op: .equals, value: $0)) },
            isQueryMode: false
        ))
    }

    private static func always(_: NavigationPlace) -> Bool {
        true
    }

    @Test("a new place is appended; Back then a new place clears Forward")
    func appendClearsForward() {
        var history = NavigationHistory(start: .devicesTable)
        #expect(history.record(lamp) == .appended)
        #expect(history.record(.dataOverview) == .appended)
        #expect(history.back(isAvailable: Self.always) == lamp)
        #expect(history.forwardTarget(isAvailable: Self.always) == .dataOverview)
        history.record(.credentials)
        #expect(history.entries == [.devicesTable, lamp, .credentials])
        #expect(history.forwardTarget(isAvailable: Self.always) == nil)
    }

    @Test("a shown place whose target is gone falls back in place: dead entry dropped, Forward kept")
    func fallBackKeepsForward() {
        var history = NavigationHistory(start: .devicesTable)
        history.record(lamp)
        history.record(.credentials)
        _ = history.back(isAvailable: Self.always)
        let lampGone = { (place: NavigationPlace) in place != lamp }
        #expect(history.record(.devicesTable, isAvailable: lampGone) == .updated, "merged with the table before it")
        #expect(history.entries == [.devicesTable, .credentials])
        #expect(history.current == .devicesTable)
        #expect(history.forwardTarget(isAvailable: Self.always) == .credentials)

        var alone = NavigationHistory(start: lamp)
        alone.record(.credentials)
        _ = alone.back(isAvailable: Self.always)
        #expect(alone.record(.devicesTable, isAvailable: lampGone) == .replaced)
        #expect(alone.entries == [.devicesTable, .credentials])
        #expect(alone.forwardTarget(isAvailable: Self.always) == .credentials)
    }

    @Test("the same place twice is one entry; its filters update that entry")
    func samePlaceUpdates() {
        var history = NavigationHistory(start: .devicesTable)
        history.record(table("events", filters: ["brightness", "on"]))
        #expect(history.record(table("events", filters: ["brightness", "on"])) == .updated)
        #expect(history.record(table("events", filters: ["on"])) == .updated)
        #expect(history.entries.count == 2)
        guard case let .dataTable(place) = history.current else {
            Issue.record("not a table")
            return
        }
        #expect(place.filters.map(\.filter.value) == ["on"])
        #expect(history.record(.settings(.general)) == .appended)
        #expect(history.record(.settings(.homekit)) == .updated, "a pane change is the same Settings place")
        #expect(history.record(table("other")) == .appended)
    }

    @Test("previous / next device replaces the page's entry; the first Flow opened replaces an empty Flows")
    func siblingReplaces() {
        var history = NavigationHistory(start: .flow(nil))
        #expect(history.record(.flow(FlowID())) == .replaced)
        history.record(.devicesTable)
        history.record(lamp)
        #expect(history.record(motion) == .replaced)
        #expect(history.entries.count == 3)
        #expect(history.back(isAvailable: Self.always) == .devicesTable)
    }

    @Test("at most 50 entries, the oldest dropped first")
    func cap() {
        var history = NavigationHistory(start: .devicesTable)
        for index in 0 ..< 60 {
            history.record(table("t\(index)"))
        }
        #expect(history.entries.count == NavigationHistory.capacity)
        #expect(history.entries.first == table("t10"))
        #expect(history.current == table("t59"))
        #expect(history.index == NavigationHistory.capacity - 1)
    }

    @Test("Back and Forward skip and drop gone places; with nothing left they do not move")
    func skipsGone() {
        var history = NavigationHistory(start: .devicesTable)
        history.record(lamp)
        history.record(.dataOverview)
        history.record(.credentials)
        let gone: (NavigationPlace) -> Bool = { $0 != .dataOverview }
        #expect(history.back(isAvailable: gone) == lamp)
        #expect(history.entries == [.devicesTable, lamp, .credentials])
        let none: (NavigationPlace) -> Bool = { _ in false }
        #expect(history.back(isAvailable: none) == nil)
        #expect(history.current == lamp)
        #expect(history.entries == [lamp, .credentials])
        #expect(history.forward(isAvailable: none) == nil)
        #expect(history.entries == [lamp])
    }

    @Test("a purge keeps the shown entry and merges neighbours that became one place")
    func purge() {
        var history = NavigationHistory(start: .devicesTable)
        history.record(lamp)
        history.record(.devicesTable)
        history.record(.credentials)
        history.removeAll { $0 == lamp || $0 == .credentials }
        #expect(history.entries == [.devicesTable, .credentials], "the shown entry stays; the two tables merge")
        #expect(history.current == .credentials)
        #expect(history.backTarget(isAvailable: Self.always) == .devicesTable)
    }
}
