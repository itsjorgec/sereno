// PaletteSearchTests — fuzzy ranking, grouping, filtering and find mode (DESIGN §5 "Add" / "Find", D-05).

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Palette search")
@MainActor
struct PaletteSearchTests {
    let porch = PaletteFixture.porch()
    let garage = PaletteFixture.garage()
    let lamp = Device(
        id: DeviceID(backend: "homekit", accessory: "porch", service: "lamp"), backend: "homekit",
        name: "Porch lamp", room: "Outside", type: DeviceType("light"), capabilities: [.onOff],
        reachable: true, lastSeen: nil, state: [:]
    )

    var context: PaletteContext {
        PaletteContext(flows: [porch, garage], openFlowID: porch.id, devices: [lamp])
    }

    private func titles(_ sections: [PaletteSection], _ group: PaletteGroup) -> [String] {
        sections.first { $0.group == group }?.items.map(\.title) ?? []
    }

    @Test("fuzzy ranking puts a prefix and consecutive match first")
    func fuzzyRanking() {
        #expect(FuzzyMatch.score("noti", "Notify") ?? 0 > FuzzyMatch.score("noti", "Condition") ?? -1)
        let sections = PaletteSearch.sections(mode: .commands, query: "no", context: context)
        #expect(titles(sections, .actions).first == "Notify")
    }

    @Test("an empty query lists the 11 types, the Flows and the commands, and no devices")
    func emptyQuery() {
        let sections = PaletteSearch.sections(mode: .commands, query: "", context: context)
        #expect(sections.map(\.group) == [.actions, .flows, .commands])
        #expect(titles(sections, .actions).count == 11)
        #expect(titles(sections, .flows) == ["Porch lights", "Garage door alert"])
    }

    @Test("Actions keep the tray's category order for an empty query")
    func actionOrder() {
        let actions = PaletteSearch.actions("")
        #expect(actions.map(\.title).first == ActionType.allCases.first?.label)
        #expect(actions.compactMap(\.type) == ActionType.allCases)
    }

    @Test("a device name query adds the Devices group and choosing opens the Devices section")
    func devices() throws {
        let sections = PaletteSearch.sections(mode: .commands, query: "lamp", context: context)
        let item = try #require(sections.first { $0.group == .devices }?.items.first)
        #expect(item.title == "Porch lamp")
        #expect(item.detail == "Outside")
        #expect(item.choice == .openDevices(lamp.id))
    }

    @Test("a Flow row opens that Flow and marks the open one")
    func flows() throws {
        let sections = PaletteSearch.sections(mode: .commands, query: "garage", context: context)
        let item = try #require(sections.first { $0.group == .flows }?.items.first)
        #expect(item.choice == .openFlow(garage.id))
        let open = PaletteSearch.flows("porch", context).first
        #expect(open?.detail == "Open")
    }

    @Test("Flows beyond the limit are cut")
    func flowLimit() {
        let many = (0 ..< 20).map { Flow(slug: Slug(rawValue: "f\($0)") ?? "f", name: "Flow \($0)") }
        let sections = PaletteSearch.sections(mode: .commands, query: "", context: PaletteContext(flows: many))
        #expect(titles(sections, .flows).count == PaletteSearch.flowLimit)
    }

    @Test("Commands carry right-aligned shortcut hints")
    func commandHints() throws {
        let commands = PaletteSearch.commands("")
        let run = try #require(commands.first { $0.choice == .command(.runFlow) })
        #expect(run.shortcut == "⌘R")
        let layout = try #require(commands.first { $0.choice == .command(.autoLayout) })
        #expect(layout.shortcut == "⇧⌥L")
        #expect(commands.first { $0.choice == .command(.toggleGrid) }?.shortcut == nil)
    }

    @Test("the palette does not list itself or the canvas-only rename")
    func commandExclusions() {
        let choices = PaletteSearch.commands("").map(\.choice)
        #expect(!choices.contains(.command(.commandPalette)))
        #expect(!choices.contains(.command(.rename)))
        #expect(choices.contains(.command(.findInFlow)))
        #expect(choices.contains(.command(.newFlow)))
        #expect(choices.contains(.command(.exportFlow)))
        #expect(choices.contains(.command(.settings)))
    }

    @Test("command search is fuzzy over the title")
    func commandSearch() {
        let titles = PaletteSearch.commands("tgsb").map(\.title)
        #expect(titles.first == "Toggle Sidebar")
        #expect(PaletteSearch.commands("zzzz").isEmpty)
    }

    @Test("add mode lists only the Action types")
    func addMode() {
        let sections = PaletteSearch.sections(mode: .add, query: "", context: context)
        #expect(sections.map(\.group) == [.actions])
        #expect(PaletteSearch.sections(mode: .add, query: "zzzz", context: context).isEmpty)
    }

    @Test("an Action row adds that type")
    func actionChoice() throws {
        let item = try #require(PaletteSearch.actions("webhook").first)
        #expect(item.choice == .addAction(.webhook))
    }

    @Test("find mode lists this Flow's nodes only, in declaration order for an empty query")
    func findAll() {
        let sections = PaletteSearch.sections(mode: .findInFlow, query: "", context: context)
        #expect(sections.map(\.group) == [.nodes])
        #expect(titles(sections, .nodes) == ["Motion", "Alert", "Lamp"])
    }

    @Test("find matches by name, slug and type label")
    func findByNameSlugType() {
        func hits(_ query: String) -> [String] {
            titles(PaletteSearch.sections(mode: .findInFlow, query: query, context: context), .nodes)
        }
        #expect(hits("lam") == ["Lamp"])
        #expect(hits("alert") == ["Alert"])
        #expect(hits("device action") == ["Lamp"])
    }

    @Test("find matches config text as a substring")
    func findByConfig() {
        func hits(_ query: String) -> [String] {
            titles(PaletteSearch.sections(mode: .findInFlow, query: query, context: context), .nodes)
        }
        #expect(hits("someone is at") == ["Alert"])
        #expect(hits("$device.porch") == ["Motion"])
        #expect(hits("motion.value") == ["Alert"])
        #expect(hits("80") == ["Lamp"])
        #expect(hits("nonexistent text").isEmpty)
    }

    @Test("a name match outranks a config-only match")
    func nameBeatsConfig() {
        // "motion" is Motion's name and slug, and appears in Alert's body template.
        let titles = titles(PaletteSearch.sections(mode: .findInFlow, query: "motion", context: context), .nodes)
        #expect(titles == ["Motion", "Alert"].filter { titles.contains($0) })
        #expect(titles.contains("Motion"))
    }

    @Test("choosing a find result selects the node")
    func findChoice() throws {
        let item = try #require(PaletteSearch.sections(mode: .findInFlow, query: "lamp", context: context)[0].items
            .first)
        #expect(item.choice == .selectNode("lamp"))
        #expect(item.detail == "lamp · Device Action")
    }

    @Test("find in Flow without an open Flow falls back to the Commands list (no nodes)")
    func findNoFlow() {
        let none = PaletteContext(flows: [porch], openFlowID: nil)
        let sections = PaletteSearch.sections(mode: .findInFlow, query: "", context: none)
        #expect(sections.allSatisfy { $0.group != .nodes })
    }

    @Test("⌘⇧F results read “Flow › node” and open the Flow before selecting")
    func acrossFlows() throws {
        let sections = PaletteSearch.sections(mode: .findAcrossFlows, query: "garage is open", context: context)
        let item = try #require(sections.first?.items.first)
        #expect(item.title == "Garage door alert › Tell")
        #expect(item.choice == .openNode(garage.id, "tell"))
    }

    @Test("⌘⇧F searches every Flow and ranks the best match first")
    func acrossFlowsRanking() {
        let titles = titles(PaletteSearch.sections(mode: .findAcrossFlows, query: "alert", context: context), .nodes)
        #expect(titles.contains("Porch lights › Alert"))
        #expect(titles.contains("Garage door alert › Door") || titles.contains("Garage door alert › Tell"))
        #expect(titles.first == "Porch lights › Alert")
    }

    @Test("config text flattens nested values and keys")
    func configText() {
        let action = PaletteFixture.action("t", .transform, x: 0, y: 0, config: [
            "template": ["greeting": "hello", "n": 3, "flag": true, "list": ["a", 2.5]],
        ])
        let text = PaletteSearch.configText(of: action)
        for part in ["template", "greeting", "hello", "3", "true", "list", "a", "2.5"] {
            #expect(text.contains(part))
        }
    }

    @Test("flat items follow the section order, for ↑↓")
    func flatItems() {
        let sections = PaletteSearch.sections(mode: .commands, query: "", context: context)
        let flat = PaletteSearch.flatItems(sections)
        #expect(flat.first?.group == .actions)
        #expect(flat.last?.group == .commands)
        #expect(flat.count == sections.reduce(0) { $0 + $1.items.count })
    }
}

@Suite("Palette model")
@MainActor
struct PaletteModelTests {
    static let open: PaletteContext = {
        let flow = PaletteFixture.porch()
        return PaletteContext(flows: [flow], openFlowID: flow.id)
    }()

    @Test("↑↓ wrap and typing resets the highlight")
    func navigation() {
        let model = PaletteModel(mode: .add, context: Self.open)
        let count = model.items.count
        #expect(count == 11)
        model.move(-1)
        #expect(model.highlighted == count - 1)
        model.move(1)
        #expect(model.highlighted == 0)
        model.move(2)
        model.query = "n"
        #expect(model.highlighted == 0)
    }

    @Test("↩ chooses the highlighted row, which follows the ranking")
    func highlightedItem() {
        let model = PaletteModel(mode: .add, context: Self.open)
        model.query = "webhook"
        #expect(model.highlightedItem?.choice == .addAction(.webhook))
    }

    @Test("switching mode clears the query")
    func modeSwitch() {
        let model = PaletteModel(mode: .commands)
        model.query = "abc"
        model.setMode(.findInFlow)
        #expect(model.query.isEmpty)
        #expect(model.mode == .findInFlow)
        model.query = "keep"
        model.setMode(.findInFlow)
        #expect(model.query == "keep")
    }

    @Test("an empty result has no highlighted row and moving is a no-op")
    func empty() {
        let model = PaletteModel(mode: .add, context: Self.open)
        model.query = "zzzz"
        model.move(1)
        #expect(model.highlightedItem == nil)
    }

    @Test("a canvas request opens the palette in add mode, a bare ⌘K request in command mode")
    func modeForRequest() {
        #expect(PaletteLauncher.mode(for: PaletteRequest(), requested: nil) == .commands)
        #expect(PaletteLauncher.mode(for: PaletteRequest(anchor: .zero), requested: nil) == .add)
        #expect(PaletteLauncher.mode(for: PaletteRequest(insertOn: Edge(from: "a", to: "b")), requested: nil) == .add)
        #expect(PaletteLauncher.mode(for: PaletteRequest(anchor: .zero), requested: .findInFlow) == .findInFlow)
    }

    @Test("the launcher hands a requested mode over once")
    func launcherConsume() {
        let launcher = PaletteLauncher()
        launcher.requestedMode = .findAcrossFlows
        #expect(launcher.consume() == .findAcrossFlows)
        #expect(launcher.consume() == nil)
    }
}
