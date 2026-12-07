@testable import FlowUI
import Foundation
import Testing

struct FlowRowPresentationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(enabled: Bool, _ summary: FlowRunSummary?) -> FlowRowPresentation {
        FlowRowPresentation(enabled: enabled, summary: summary, now: now)
    }

    private var succeeded: FlowRunSummary {
        FlowRunSummary(dot: .succeeded, at: now.addingTimeInterval(-9 * 60))
    }

    @Test("the Disabled pill shows only on a disabled Flow")
    func pillOnlyWhenDisabled() {
        #expect(row(enabled: false, succeeded).showsDisabledPill)
        #expect(row(enabled: false, nil).showsDisabledPill)
        #expect(!row(enabled: true, succeeded).showsDisabledPill)
        #expect(!row(enabled: true, nil).showsDisabledPill)
        #expect(FlowRowPresentation.disabledPillText == "Disabled")
    }

    @Test("a disabled Flow's dot is hollow whatever its last run; an enabled one is filled unless never run")
    func dotStyle() {
        for dot in [FlowRunSummary.Dot.succeeded, .failed, .aborted, .running] {
            let summary = FlowRunSummary(dot: dot, at: now)
            #expect(row(enabled: false, summary).dotIsHollow)
            #expect(!row(enabled: true, summary).dotIsHollow)
            #expect(row(enabled: false, summary).dot == dot)
        }
        #expect(row(enabled: true, nil).dotIsHollow)
        #expect(row(enabled: true, .never).dotIsHollow)
    }

    @Test("only a disabled Flow's text is dimmed, by the token")
    func textOpacity() {
        #expect(row(enabled: true, succeeded).textOpacity == 1)
        #expect(row(enabled: false, succeeded).textOpacity == DesignTokens.Metrics.FlowRow.disabledTextOpacity)
    }

    @Test("the dot's tooltip names the last run and when", arguments: [
        (FlowRunSummary.Dot.succeeded, "Last run succeeded 9 min ago"),
        (.failed, "Last run failed 9 min ago"),
        (.aborted, "Last run was stopped 9 min ago"),
        (.running, "Running now"),
        (.never, "Never run"),
    ])
    func tooltip(dot: FlowRunSummary.Dot, expected: String) {
        let summary = FlowRunSummary(dot: dot, at: now.addingTimeInterval(-9 * 60))
        #expect(row(enabled: true, summary).dotDescription == expected)
        #expect(row(enabled: false, summary).dotDescription == expected)
    }

    @Test("no summary reads Never run; a run with no time names only the outcome")
    func tooltipEdges() {
        #expect(row(enabled: true, nil).dotDescription == "Never run")
        #expect(row(enabled: true, FlowRunSummary(dot: .failed)).dotDescription == "Last run failed")
    }

    @Test("VoiceOver hears disabled, home missing and the last run")
    func accessibilityLabel() {
        #expect(row(enabled: false, succeeded).accessibilityLabel(name: "Porch", homeMissing: false)
            == "Porch, disabled, Last run succeeded 9 min ago")
        #expect(row(enabled: true, succeeded).accessibilityLabel(name: "Porch", homeMissing: false)
            == "Porch, Last run succeeded 9 min ago")
        #expect(row(enabled: false, nil).accessibilityLabel(name: "Porch", homeMissing: true)
            == "Porch, disabled, home missing, Never run")
    }
}
