// PaletteAnywhereTests — task 7.6: ⌘K and ⌘⇧F without an open Flow, the Add/Find fallback hint, choosing a Flow,
// and no singleton left behind.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Palette without a document")
@MainActor
struct PaletteAnywhereTests {
    let porch = PaletteFixture.porch()
    let garage = PaletteFixture.garage()

    private var noFlowContext: PaletteContext {
        PaletteContext(flows: [porch, garage])
    }

    private func makeModel() throws -> AppModel {
        let model = try AppModel(
            runtime: UITest.runtime(), defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil
        )
        model.flows = [porch, garage]
        return model
    }

    @Test("without a Flow ⌘K lists Flows and Commands, never Actions")
    func sectionsWithoutDocument() {
        let sections = PaletteSearch.sections(mode: .commands, query: "", context: noFlowContext)
        #expect(sections.map(\.group) == [.flows, .commands])
        #expect(PaletteSearch.sections(mode: .commands, query: "notify", context: noFlowContext)
            .allSatisfy { $0.group != .actions })
    }

    @Test("with a Flow the Actions group is back")
    func sectionsWithDocument() {
        let context = PaletteContext(flows: [porch, garage], openFlowID: porch.id)
        let sections = PaletteSearch.sections(mode: .commands, query: "", context: context)
        #expect(sections.map(\.group) == [.actions, .flows, .commands])
    }

    @Test("Add and Find in Flow fall back to Commands with a hint when no Flow is open")
    func fallbackHint() {
        for requested in [PaletteMode.add, .findInFlow] {
            let model = PaletteModel(mode: requested, context: noFlowContext)
            #expect(model.effectiveMode == .commands)
            #expect(model.hint == "Open a Flow to add actions")
            #expect(model.sections.map(\.group) == [.flows, .commands])
        }
        let across = PaletteModel(mode: .findAcrossFlows, context: noFlowContext)
        #expect(across.effectiveMode == .findAcrossFlows)
        #expect(across.hint == nil)
        let open = PaletteModel(mode: .add, context: PaletteContext(flows: [porch], openFlowID: porch.id))
        #expect(open.effectiveMode == .add)
        #expect(open.hint == nil)
    }

    @Test("the Commands group hides what the relay says is disabled")
    func commandsFilteredByEnabled() throws {
        let model = try makeModel()
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: model))
        let disabled = Set(MenuCommand.allCases.filter { !relay.isEnabled($0) })
        #expect(disabled.contains(.save))
        let context = PaletteContext(flows: [porch], disabledCommands: disabled)
        let commands = PaletteSearch.sections(mode: .commands, query: "", context: context)
            .first { $0.group == .commands }?.items.map(\.choice) ?? []
        #expect(!commands.contains(.command(.save)))
        #expect(commands.contains(.command(.newFlow)))
    }

    @Test("⌘K and ⌘⇧F are enabled with no document; ⌘F is not")
    func bindingsWithoutDocument() throws {
        let model = try makeModel()
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: model))
        #expect(model.document == nil)
        #expect(relay.isEnabled(.commandPalette))
        #expect(relay.isEnabled(.findAcrossFlows))
        #expect(!relay.isEnabled(.findInFlow))
    }

    @Test("⌘K without a document sets the model request and mode; ⌘⇧F switches the mode")
    func openOnModel() throws {
        let model = try makeModel()
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: model))
        #expect(relay.perform(.commandPalette))
        #expect(model.palette.request == PaletteRequest())
        #expect(model.palette.requestedMode == .commands)
        #expect(relay.perform(.findAcrossFlows))
        #expect(model.palette.requestedMode == .findAcrossFlows)
    }

    @Test("⌘K with a Flow open still uses the document's request")
    func openOnDocument() throws {
        let model = try makeModel()
        model.open(porch.id)
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: model))
        #expect(relay.perform(.commandPalette))
        #expect(model.document?.paletteRequest != nil)
        #expect(model.palette.request == nil)
    }

    @Test("choosing a Flow opens it, selects the Flows section and clears the request")
    func chooseFlow() throws {
        let model = try makeModel()
        model.selectedSection = .devices
        model.palette.request = PaletteRequest()
        PaletteActions.perform(.openFlow(garage.id), document: nil, model: model, relay: MenuActionRelay())
        #expect(model.openFlowID == garage.id)
        #expect(model.selectedSection == .flows)
        #expect(model.palette.request == nil)
    }

    @Test("cross-Flow find opens the Flow and leaves a centre request on its document")
    func chooseNode() throws {
        let model = try makeModel()
        model.palette.request = PaletteRequest()
        let slug = try #require(garage.actions.first?.slug)
        PaletteActions.perform(.openNode(garage.id, slug), document: nil, model: model, relay: MenuActionRelay())
        #expect(model.document?.flow.id == garage.id)
        #expect(model.document?.centerRequest?.slug == slug)
        #expect(model.document?.selection == [slug])
    }

    @Test("adding an action needs a document and does nothing without one")
    func addWithoutDocument() throws {
        let model = try makeModel()
        model.palette.request = PaletteRequest()
        PaletteActions.perform(.addAction(.notify), document: nil, model: model, relay: MenuActionRelay())
        #expect(model.palette.request == nil)
    }

    @Test("no PaletteLauncher.shared remains in the packages")
    func noSingleton() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let needle = "PaletteLauncher" + ".shared"
        let sources = root.appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        #expect(!files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains(needle), "\(file.lastPathComponent)")
        }
    }
}
