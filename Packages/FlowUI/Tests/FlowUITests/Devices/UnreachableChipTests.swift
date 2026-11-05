@testable import FlowUI
import Testing

struct UnreachableChipTests {
    @Test func shortensToTheCountInTheNarrowLayout() {
        #expect(UnreachableChip.label(count: 2, short: false) == "2 unreachable")
        #expect(UnreachableChip.label(count: 2, short: true) == "2")
    }
}
