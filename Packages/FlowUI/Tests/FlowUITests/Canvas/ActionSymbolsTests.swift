import FlowEngine
@testable import FlowUI
import Testing

@Suite("ActionSymbols")
struct ActionSymbolsTests {
    @Test(arguments: ActionType.allCases)
    func everyActionTypeHasASymbol(type: ActionType) {
        let name = ActionSymbols.name(for: type)
        #expect(!name.isEmpty)
        #expect(name != "square")
    }

    @Test func symbolsAreDistinct() {
        let names = ActionType.allCases.map { ActionSymbols.name(for: $0) }
        #expect(Set(names).count == names.count)
    }
}
