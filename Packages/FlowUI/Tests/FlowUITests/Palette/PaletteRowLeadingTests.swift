// PaletteRowLeadingTests — D-59: action and node rows lead with the action's icon tile; every other row keeps its
// group symbol.

import FlowEngine
@testable import FlowUI
import Testing

@MainActor
struct PaletteRowLeadingTests {
    @Test("every Add Action row leads with its own action icon")
    func actionRowsShowTheirType() throws {
        let model = PaletteModel(mode: .add, context: PalettePreview.context)
        let actions = model.items.filter { $0.group == .actions }
        try #require(actions.count == ActionType.allCases.count)
        for item in actions {
            let type = try #require(item.type)
            #expect(item.leading == .actionIcon(type))
            #expect(item.choice == .addAction(type))
        }
    }

    @Test("Find in Flow node rows lead with the node's action icon")
    func nodeRowsShowTheirType() throws {
        let model = PaletteModel(mode: .findInFlow, context: PalettePreview.context)
        let nodes = model.items.filter { $0.group == .nodes }
        try #require(!nodes.isEmpty)
        for item in nodes {
            #expect(try item.leading == .actionIcon(#require(item.type)))
        }
    }

    @Test("Flows, Devices and Commands rows keep their group symbol")
    func otherRowsKeepTheirSymbol() throws {
        let model = PaletteModel(mode: .commands, context: PalettePreview.context)
        let expected: [PaletteGroup: String] = [
            .flows: AppSection.flows.symbol, .devices: AppSection.devices.symbol, .commands: "command",
        ]
        model.query = "o"
        let others = model.items.filter { $0.type == nil }
        try #require(Set(others.map(\.group)) == Set(expected.keys))
        for item in others {
            #expect(try item.leading == .symbol(#require(expected[item.group])))
        }
    }
}
