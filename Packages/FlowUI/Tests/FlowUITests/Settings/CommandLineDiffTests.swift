// CommandLineDiffTests — the "Review changes…" line diff (D-165): prefix and suffix kept, LCS in the middle, the
// unified view with context and gaps, and the fallback for a middle too large to diff.

@testable import FlowUI
import Foundation
import Testing

struct CommandLineDiffTests {
    private func kinds(_ lines: [CommandDiffLine]) -> String {
        lines.map { $0.marker.isEmpty ? "~" : $0.marker }.joined()
    }

    @Test func linesDropOnlyTheFinalNewline() {
        #expect(CommandLineDiff.lines(Data("a\nb\n".utf8)) == ["a", "b"])
        #expect(CommandLineDiff.lines(Data("a\n\nb".utf8)) == ["a", "", "b"])
        #expect(CommandLineDiff.lines(Data()) == [])
    }

    @Test func identicalIsAllSameAndUnifiedIsEmpty() {
        let lines = ["#!/bin/zsh", "# sereno: name = Hello", "exec /bin/date"]
        #expect(CommandLineDiff.diff(old: lines, new: lines).allSatisfy { $0.kind == .same })
        #expect(CommandLineDiff.unified(old: lines, new: lines).isEmpty)
    }

    @Test func oneChangedLineIsRemovedThenAdded() {
        let old = ["#!/bin/zsh", "# sereno: name = Hello", "exec /bin/date"]
        let new = ["#!/bin/zsh", "# sereno: name = Hi", "exec /bin/date"]
        let diff = CommandLineDiff.diff(old: old, new: new)
        #expect(kinds(diff) == " -+ ")
        #expect(diff[1].text == "# sereno: name = Hello")
        #expect(diff[2].text == "# sereno: name = Hi")
    }

    @Test func insertionsAndDeletionsInTheMiddle() {
        let old = ["a", "b", "c", "d", "e"]
        let new = ["a", "c", "x", "d", "e", "f"]
        let diff = CommandLineDiff.diff(old: old, new: new)
        #expect(diff.filter { $0.kind == .removed }.map(\.text) == ["b"])
        #expect(diff.filter { $0.kind == .added }.map(\.text) == ["x", "f"])
        #expect(diff.filter { $0.kind != .added }.map(\.text) == old, "old lines in order")
        #expect(diff.filter { $0.kind != .removed }.map(\.text) == new, "new lines in order")
    }

    @Test func emptySides() {
        #expect(kinds(CommandLineDiff.diff(old: [], new: ["a", "b"])) == "++")
        #expect(kinds(CommandLineDiff.diff(old: ["a"], new: [])) == "-")
    }

    @Test func unifiedKeepsContextAndCollapsesTheRest() {
        let old = (1 ... 20).map { "line \($0)" }
        var new = old
        new[9] = "changed"
        let unified = CommandLineDiff.unified(old: old, new: new, context: 2)
        #expect(unified.first == CommandDiffLine(kind: .gap, text: "… 7 unchanged lines"))
        #expect(unified.last == CommandDiffLine(kind: .gap, text: "… 8 unchanged lines"))
        #expect(kinds(unified) == "~  -+  ~")
    }

    @Test func aSingleSkippedLineSaysLine() {
        let old = ["a", "b", "c", "d"]
        let new = ["a", "b", "c", "x"]
        let unified = CommandLineDiff.unified(old: old, new: new, context: 2)
        #expect(unified.first?.text == "… 1 unchanged line")
    }

    @Test func aHugeMiddleFallsBackToRemovedThenAdded() {
        let count = 2100 // 2100 × 2100 > maxCells
        let old = (0 ..< count).map { "old \($0)" }
        let new = (0 ..< count).map { "new \($0)" }
        let diff = CommandLineDiff.diff(old: old, new: new)
        #expect(diff.count == 2 * count)
        #expect(diff.prefix(count).allSatisfy { $0.kind == .removed })
        #expect(diff.suffix(count).allSatisfy { $0.kind == .added })
    }
}
