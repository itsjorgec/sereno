// DevicePickerSmoothTests — what keeps the device picker's scroll smooth (2026-11-05: "the scroll in the device picker
// skips"), counted rather than timed: a highlight change computes no listing and asks for no scroll unless it came
// from the keyboard; it flips at most two row flags; a live reading rewrites only the device that changed; the
// readings line picks its count from widths with `ViewThatFits`'s rule. Then the two keys D-88 left open: Space
// while a search is typed, and → / ← on "Other accessories".

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

/// A Home the size of the owner's (about 70 devices), in ten rooms, plus one accessory under "Other accessories".
@MainActor
enum LargeHome {
    static let devices: [Device] = (0 ..< 70).map { index in
        PickerHome.device(
            "d\(index)", "Device \(index)", room: "Room \(index % 10)", type: .light, [.onOff, .brightness],
            state: ["on_off": .bool(index.isMultiple(of: 2)), "brightness": .number(Double(index))]
        )
    } + [PickerHome.hub]

    static func model(mode: DevicePickerMode = .trigger) -> DevicePickerModel {
        DevicePickerModel(devices: devices, mode: mode, allowsAny: true, suggestion: nil, homeLoaded: true)
    }
}

@MainActor
@Suite("Device picker: scrolling stays cheap")
struct DevicePickerSmoothTests {
    @Test("Hovering and arrowing through every row computes the listing once")
    func listingOncePerInput() {
        let model = LargeHome.model()
        let targets = DevicePickerKeys.targets(model.listing)
        #expect(model.listingComputations == 1)
        model.start(selection: [])
        for id in targets {
            model.hover(id)
        }
        for _ in 0 ..< 40 {
            model.move(by: 1)
        }
        _ = model.listing
        #expect(model.listingComputations == 1, "a highlight never recomputes the listing")
        model.setQuery("Device 1")
        _ = model.listing
        _ = model.listing
        #expect(model.listingComputations == 2, "a search computes it once")
        model.setQuery("Device 1")
        #expect(model.listingComputations == 2, "the same text is not a change")
    }

    @Test("The pointer never scrolls the list; the keyboard and the list's own reset do")
    func hoverDoesNotScroll() throws {
        let model = LargeHome.model()
        let targets = DevicePickerKeys.targets(model.listing)
        model.start(selection: [])
        let opened = try #require(model.highlight.scrollRequest, "on open the list shows the highlight")
        for id in targets.dropFirst(3).prefix(30) {
            model.hover(id)
        }
        #expect(model.highlight.scrollRequest == opened, "thirty rows passed under a still pointer: no scroll")
        #expect(model.highlight.current == targets.dropFirst(3).prefix(30).last, "the highlight still follows it")
        model.move(by: 1)
        let moved = try #require(model.highlight.scrollRequest)
        #expect(moved != opened && moved.id == model.highlight.current)
        #expect(!PickerHighlight.scrolls(from: .pointer))
        #expect(PickerHighlight.scrolls(from: .keyboard) && PickerHighlight.scrolls(from: .list))
    }

    @Test("A highlight change flips two row flags, whatever the number of rows")
    func twoFlagsPerChange() {
        let model = LargeHome.model()
        let targets = DevicePickerKeys.targets(model.listing)
        let flags = targets.map(model.highlight.flag)
        model.hover(targets[0])
        let before = model.highlight.flagWrites
        model.hover(targets[1])
        #expect(model.highlight.flagWrites - before == 2)
        #expect(flags.filter(\.isHot).count == 1 && flags[1].isHot)
        model.hover(targets[1])
        #expect(model.highlight.flagWrites - before == 2, "the same row again writes nothing")
    }

    @Test("A live reading rewrites only the device that changed, and never the listing")
    func feedTickRewritesOneRow() throws {
        let model = LargeHome.model()
        let rows = model.listing.visibleRows
        let boxes = rows.map(model.liveDevice(for:))
        var next = LargeHome.devices
        next[5].state["brightness"] = 99
        model.update(devices: next)
        #expect(model.liveWrites == 1)
        #expect(model.listingComputations == 1, "values are not structure")
        let changed = try #require(boxes.first { $0.device.id == next[5].id })
        #expect(changed.device.state["brightness"] == 99)
        model.update(devices: next)
        #expect(model.liveWrites == 1, "the same values again write nothing")
        for tick in 0 ..< 20 {
            next[tick].reachable.toggle()
            model.update(devices: next)
        }
        #expect(model.liveWrites == 21 && model.listingComputations == 1)
    }

    @Test("A rename, a new device or a new capability is structure: the listing is recomputed")
    func structureRecomputes() {
        let model = LargeHome.model()
        _ = model.listing
        var next = LargeHome.devices
        next[0].name = "Den Lights"
        model.update(devices: next)
        #expect(model.listing.visibleRows.contains { $0.device.name == "Den Lights" })
        #expect(model.listingComputations == 2)
        next.append(PickerHome.patio)
        model.update(devices: next)
        _ = model.listing
        #expect(model.listingComputations == 3)
    }

    @Test("A new row shows the live device even when the listing was computed from an older copy")
    func newRowIsLive() throws {
        let model = LargeHome.model()
        let row = try #require(model.listing.visibleRows.first)
        var next = LargeHome.devices
        let index = try #require(next.firstIndex { $0.id == row.device.id })
        next[index].state["on_off"] = false
        model.update(devices: next)
        #expect(model.liveDevice(for: row).device.state["on_off"] == false)
    }

    @Test("A row model is computed from the live device; unchanged inputs give an equal model")
    func rowModel() throws {
        let row = try #require(DeviceListing.picker(devices: PickerHome.all, mode: .action).visibleRows.first {
            $0.device == PickerHome.lock
        })
        let now = Date(timeIntervalSince1970: 5000)
        let first = DevicePickerRowModel.make(row: row, device: PickerHome.lock, mode: .action, now: now)
        #expect(first == DevicePickerRowModel.make(row: row, device: PickerHome.lock, mode: .action, now: now))
        #expect(first.spoken == "Back Door, Lock, Kitchen. Lock Secured, Battery 28%. Reachable.")
        var low = PickerHome.lock
        low.state["battery"] = 5
        let live = DevicePickerRowModel.make(row: row, device: low, mode: .action, now: now)
        #expect(live != first && live.spoken.contains("Battery 5%"))
        #expect(live.dimmed == ["battery"])
    }
}

@Suite("Device picker readings line: measured once")
struct DevicePickerReadingFitTests {
    private let spacing: CGFloat = 12

    @Test("Every reading when they all fit; no +N")
    func allFit() {
        let count = DevicePickerReadingFit.visibleCount(
            readingWidths: [40, 50, 30], overflowWidths: [0: 20, 1: 20, 2: 20], spacing: spacing, available: 200
        )
        #expect(count == 3)
        #expect(DevicePickerReadingFit.width(
            visible: 3, readingWidths: [40, 50, 30], overflowWidths: [:], spacing: spacing
        ) == 144)
    }

    @Test("Whole readings only, then the +N for that count, as ViewThatFits would choose")
    func fold() {
        // All three: 144. Two and "+1": 40 + 50 + 20 + 24 = 134. One and "+2": 40 + 20 + 12 = 72.
        let widths: [CGFloat] = [40, 50, 30]
        let overflows: [Int: CGFloat] = [0: 20, 1: 20, 2: 20]
        #expect(DevicePickerReadingFit.visibleCount(
            readingWidths: widths, overflowWidths: overflows, spacing: spacing, available: 140
        ) == 2)
        #expect(DevicePickerReadingFit.visibleCount(
            readingWidths: widths, overflowWidths: overflows, spacing: spacing, available: 100
        ) == 1)
        #expect(DevicePickerReadingFit.visibleCount(
            readingWidths: widths, overflowWidths: overflows, spacing: spacing, available: 10
        ) == 0, "nothing fits: the last candidate, as ViewThatFits")
    }

    @Test("One +N per count that folds something, with the table's labels")
    func overflowItems() {
        let cell = DevicePickerRowModel.cell(DeviceListing.picker(devices: [PickerHome.lock]).visibleRows[0])
        let items = DevicePickerReadingFit.overflows(for: cell)
        #expect(items.map(\.visible) == [0, 1])
        #expect(items.map(\.overflow.label) == ["+2", "+1"])
        #expect(items.map(\.overflow) == [0, 1].compactMap { ReadingFitPlan.plan(cell, visible: $0).overflow })
    }
}

@MainActor
@Suite("Device picker: Space while searching, and → ← on Other accessories (D-88)")
struct DevicePickerNewKeysTests {
    private func model() -> DevicePickerModel {
        DevicePickerModel(devices: PickerHome.all, mode: .trigger, allowsAny: false, suggestion: nil, homeLoaded: true)
    }

    @Test("Typing then Space types a space; an arrow key then Space ticks; typing again types")
    func spaceAfterTyping() {
        let model = model()
        model.start(selection: [])
        #expect(model.spaceTicks(allowsMultiple: true), "empty search: Space ticks")
        #expect(!model.spaceTicks(allowsMultiple: false), "one device only: Space is always typed")
        model.setQuery("Back")
        #expect(!model.spaceTicks(allowsMultiple: true), "\u{201C}Back\u{201D} Space is \u{201C}Back \u{201D}")
        model.move(by: 1)
        #expect(model.spaceTicks(allowsMultiple: true), "reached with ↓ since the last character")
        model.setQuery("Back ")
        #expect(!model.spaceTicks(allowsMultiple: true), "a typed character resets it")
        model.move(by: 1)
        model.hover(DevicePickerKeys.targets(model.listing)[0])
        #expect(!model.spaceTicks(allowsMultiple: true), "a highlight the pointer moved was not reached with arrows")
    }

    @Test("→ opens Other accessories from its header, ← closes it, and the caret keeps every other press")
    func headerKeys() throws {
        let model = model()
        model.start(selection: [])
        #expect(model.horizontal(1) == nil && model.horizontal(-1) == nil, "on a room's row the caret moves")
        while model.highlight.current != DevicePickerKeys.otherHeaderID {
            model.move(by: 1)
        }
        #expect(model.horizontal(-1) == nil, "← on the closed header: the caret")
        #expect(model.performHorizontal(1))
        #expect(model.otherExpanded && model.highlight.current == DevicePickerKeys.otherHeaderID)
        #expect(model.horizontal(1) == nil, "→ on the open header: the caret")
        model.move(by: 1)
        let inside = try #require(model.highlight.current)
        #expect(inside.hasPrefix("other|"), "↓ from the open header enters the group")
        #expect(model.horizontal(1) == nil)
        #expect(model.performHorizontal(-1))
        #expect(model.highlight.current == DevicePickerKeys.otherHeaderID, "← on a row inside goes to the header")
        #expect(model.otherExpanded)
        #expect(model.performHorizontal(-1))
        #expect(!model.otherExpanded && model.highlight.current == DevicePickerKeys.otherHeaderID)
    }

    @Test("While a search holds the group open its header is no stop: the first match is the first target")
    func searchHoldsOpen() throws {
        let model = model()
        model.setQuery("Aqara")
        let listing = model.listing
        let section = try #require(listing.sections.first { $0.kind == .otherAccessories })
        #expect(section.isOpen)
        let first = try #require(model.highlight.current)
        #expect(first.hasPrefix("other|"), "the search's first target is its first matching row, not the header")
        #expect(!DevicePickerKeys.targets(listing, searching: true).contains(DevicePickerKeys.otherHeaderID))
        model.move(by: -1)
        #expect(model.highlight.current == first, "↑ skips the header: nothing above the first match")
        model.move(by: 1)
        #expect(model.highlight.current == first, "↓ has nowhere else to go either")
        model.hover(DevicePickerKeys.otherHeaderID)
        #expect(model.highlight.current == first, "the pointer cannot put the highlight on a header that is no stop")
    }

    @Test("Typing a search that matches only Other accessories, then ↩, chooses the first match and closes")
    func returnAfterOtherOnlySearch() {
        let model = model()
        model.start(selection: [])
        model.setQuery("Aqara")
        let result = DevicePickerKeys.submit(
            model.highlight.current, in: model.listing, selection: [], allowsMultiple: false
        )
        #expect(result.selection == [PickerHome.hub.id.rawValue] && result.dismiss)
        #expect(!model.otherExpanded)
    }

    @Test("Without a search the header stays a stop after the last room")
    func headerStopWithoutSearch() {
        let model = model()
        model.start(selection: [])
        let targets = DevicePickerKeys.targets(model.listing, searching: false)
        #expect(targets.last == DevicePickerKeys.otherHeaderID)
        model.hover(DevicePickerKeys.otherHeaderID)
        #expect(model.highlight.current == DevicePickerKeys.otherHeaderID)
    }

    @Test("← on a row inside the open group goes to the header only when the arrow keys put the highlight there")
    func leftToHeaderNeedsKeyboard() throws {
        let model = model()
        model.setOtherExpanded(true)
        let inside = try #require(DevicePickerKeys.targets(model.listing).first { $0.hasPrefix("other|") })
        model.hover(inside)
        #expect(model.horizontal(-1) == nil, "the pointer rests on the row: ← moves the caret")
        #expect(!model.performHorizontal(-1) && model.highlight.current == inside)
        while model.highlight.current != DevicePickerKeys.otherHeaderID {
            model.move(by: -1)
        }
        model.move(by: 1)
        #expect(model.highlight.current == inside && model.highlight.source == .keyboard)
        #expect(model.horizontal(-1) == .toHeader, "reached with ↓: ← goes to the header")
        model.highlight.typed()
        #expect(model.highlight.current == inside && model.horizontal(-1) == nil, "typing hands ← back to the caret")
    }

    @Test("After typing, rows moving under a still pointer do not take the highlight; a pointer move does")
    func stillPointerAfterTyping() throws {
        let model = LargeHome.model()
        model.start(selection: [])
        let still = CGPoint(x: 100, y: 200)
        let before = DevicePickerKeys.targets(model.listing)
        model.hover(before[3], at: still)
        #expect(model.highlight.current == before[3])
        model.setQuery("Device 1")
        let first = try #require(DevicePickerKeys.targets(model.listing, searching: true).first)
        #expect(model.highlight.current == first)
        let under = try #require(DevicePickerKeys.targets(model.listing, searching: true).dropFirst(2).first)
        model.hover(under, at: still)
        #expect(model.highlight.current == first, "the row slid under the pointer: ↩ still takes the first match")
        model.hover(under, at: CGPoint(x: 101, y: 200))
        #expect(model.highlight.current == under, "the pointer moved: it takes the highlight again")
    }

    @Test("A pointer never seen before a listing change waits for a move before it takes the highlight")
    func unseenPointerAfterTyping() {
        let model = LargeHome.model()
        model.start(selection: [])
        model.setQuery("Device 2")
        let targets = DevicePickerKeys.targets(model.listing, searching: true)
        model.hover(targets[2], at: CGPoint(x: 10, y: 10))
        #expect(model.highlight.current == targets[0])
        model.hover(targets[2], at: CGPoint(x: 10, y: 12))
        #expect(model.highlight.current == targets[2])
    }

    @Test("While a search holds the group open, ← on a row inside moves the caret, even after the arrow keys")
    func leftWhileSearchHoldsOpen() throws {
        let model = model()
        model.setQuery("Aqara")
        model.move(by: 1)
        let inside = try #require(model.highlight.current)
        #expect(inside.hasPrefix("other|") && model.highlight.source == .keyboard)
        #expect(model.horizontal(-1) == nil && model.horizontal(1) == nil)
        #expect(!model.performHorizontal(-1) && model.highlight.current == inside)
    }

    @Test("Closing the group with the pointer while a row inside is highlighted keeps the highlight on its header")
    func closeKeepsHeader() {
        let model = model()
        model.setOtherExpanded(true)
        let row = DevicePickerKeys.targets(model.listing).last { $0.hasPrefix("other|") }
        model.hover(row ?? "")
        model.setOtherExpanded(false)
        #expect(model.highlight.current == DevicePickerKeys.otherHeaderID)
    }

    @Test("↩ on the header neither chooses nor closes the picker")
    func returnOnHeader() {
        let listing = DeviceListing.picker(devices: PickerHome.all)
        let result = DevicePickerKeys.submit(
            DevicePickerKeys.otherHeaderID, in: listing, selection: ["x"], allowsMultiple: false
        )
        #expect(result.selection == ["x"] && !result.dismiss)
        #expect(DevicePickerKeys.value(of: DevicePickerKeys.otherHeaderID, in: listing) == nil)
    }

    @Test("The field claims ← → only when its container does, never while composing; a lone space goes first")
    func fieldKeys() {
        let claims: (Int) -> Bool = { $0 > 0 }
        #expect(FieldKeyAction.claimedKeys(handlesMove: true, composing: false, claimsHorizontal: claims)
            == [.escape, .upArrow, .downArrow, .rightArrow])
        #expect(FieldKeyAction.claimedKeys(handlesMove: true, composing: true, claimsHorizontal: claims).isEmpty)
        #expect(FieldKeyAction.action(for: .leftArrow, composing: false) == .horizontal(-1))
        #expect(FieldKeyAction.isSpacePress(replacement: " ", composing: false))
        #expect(!FieldKeyAction.isSpacePress(replacement: " ", composing: true))
        #expect(!FieldKeyAction.isSpacePress(replacement: "a", composing: false))
        #expect(!FieldKeyAction.isSpacePress(replacement: "  ", composing: false), "a pasted run is typed")
    }
}
