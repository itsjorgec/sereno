@testable import FlowUI
import SwiftUI
import Testing

struct LabeledRowTests {
    @Test("inline labels are leading-aligned in the shared 96 pt column (D-60)")
    func labelColumnIsLeading() {
        #expect(LabeledRow<EmptyView>.labelAlignment == .leading)
        #expect(LabeledRow<EmptyView>.labelWidth == 96)
    }
}
