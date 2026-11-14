// PasteFlowTests — ⌘V on the Flows list with no Flow open (D-122, ADR 0036): a whole `sereno.flow` document on the
// clipboard goes through the import sheet and becomes a new, selected Flow; a fragment or plain text does nothing.

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Paste a Flow on the Flows list", .timeLimit(.minutes(1)))
@MainActor
struct PasteFlowTests {
    private func model(_ runtime: AppRuntime, clipboard: MemoryClipboard) async throws -> AppModel {
        let model = try AppModel(
            runtime: runtime,
            defaults: UITest.defaults(),
            clipboard: clipboard,
            autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    private static func text(_ document: FlowDocument = ImportFixtures.document()) throws -> String {
        try #require(String(bytes: ImportFixtures.data(document), encoding: .utf8))
    }

    @Test("a document on the clipboard opens the import sheet; Import saves a new Flow, selects and opens it")
    func documentBecomesANewFlow() async throws {
        let runtime = try await ImportFixtures.runtime()
        let clipboard = try MemoryClipboard(string: Self.text())
        let model = try await model(runtime, clipboard: clipboard)
        #expect(model.document == nil)
        #expect(model.flows.isEmpty)

        #expect(model.pasteFlow())
        let pasted = try #require(model.pendingPaste)
        #expect(model.pendingImport == nil)
        #expect(model.isNavigationBlocked, "the sheet is up: Back / Forward stand down")

        let sheet = try #require(await model.makeImportModel(pasted: pasted))
        let plan = try #require(sheet.flowPlan)
        #expect(plan.deviceRows.first { $0.ref == "hall_motion" }?.selection == DeviceFixtures.motion.id)
        #expect(sheet.canImport)

        let saved = try #require(await sheet.perform())
        #expect(!saved.enabled, "a pasted Flow starts disabled, like every import")
        #expect(model.flows.map(\.id) == [saved.id])
        #expect(model.openFlowID == saved.id)
        #expect(model.document?.flow.id == saved.id)
        #expect(model.selectedSection == .flows)
        #expect(model.pendingPaste == nil)
        #expect(model.message == "Imported 'Evening' (disabled)")
        await model.stop()
        await runtime.stop()
    }

    @Test("a fragment, plain text, another format or an empty clipboard does nothing")
    func fragmentAndTextDoNothing() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let clipboard = MemoryClipboard()
        let model = try await model(runtime, clipboard: clipboard)
        let document = ImportFixtures.document()

        clipboard.string = try ClipboardFragment(actions: document.actions, edges: document.edges).encoded()
        #expect(ClipboardFragment.decode(clipboard.string ?? "") != nil, "the canvas would paste this")
        #expect(!model.pasteFlow(), "a fragment has no flow header")
        clipboard.string = "turn the porch light on at sunset"
        #expect(!model.pasteFlow())
        clipboard.string = #"{"format":"sereno.backup","format_version":1,"flows":[]}"#
        #expect(!model.pasteFlow())
        clipboard.string = #"{"format":"sereno.flow","format_version":1,"flow":"not an object"}"#
        #expect(!model.pasteFlow())
        clipboard.string = nil
        #expect(!model.pasteFlow())

        #expect(model.pendingPaste == nil)
        #expect(model.pendingImport == nil)
        #expect(model.flows.isEmpty)
        #expect(model.message == nil)
        await model.stop()
        await runtime.stop()
    }

    @Test("a Flow document that will not decode opens the path and reports its problem")
    func undecodableDocumentReports() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let text = try Self.text().replacingOccurrences(of: "\"capability\"", with: "\"capabilty\"")
        let clipboard = MemoryClipboard(string: text)
        let model = try await model(runtime, clipboard: clipboard)

        #expect(model.pasteFlow())
        let pasted = try #require(model.pendingPaste)
        let sheet = try #require(await model.makeImportModel(pasted: pasted))
        #expect(sheet.flowPlan?.blocked == true, "a missing required field is a validation error, not a decode error")
        #expect(sheet.flowPlan?.errors.contains { $0.field == "capability" } == true)
        sheet.cancel()
        #expect(model.pendingPaste == nil)

        clipboard.string = try Self.text().replacingOccurrences(of: "\"edges\"", with: "\"wires\"")
        #expect(model.pasteFlow())
        let renamed = try #require(model.pendingPaste)
        #expect(await model.makeImportModel(pasted: renamed) == nil)
        #expect(model.pendingPaste == nil)
        #expect(model.message?.hasPrefix("Could not import the pasted Flow") == true)
        #expect(model.flows.isEmpty)
        await model.stop()
        await runtime.stop()
    }

    @Test("a second paste of the same slug offers Replace or Import as copy, like a file")
    func secondPasteConflicts() async throws {
        let runtime = try await ImportFixtures.runtime()
        let clipboard = try MemoryClipboard(string: Self.text())
        let model = try await model(runtime, clipboard: clipboard)
        #expect(model.pasteFlow())
        let firstPaste = try #require(model.pendingPaste)
        let firstSheet = try #require(await model.makeImportModel(pasted: firstPaste))
        let first = try #require(await firstSheet.perform())
        model.open(nil)

        #expect(model.pasteFlow())
        let secondPaste = try #require(model.pendingPaste)
        let sheet = try #require(await model.makeImportModel(pasted: secondPaste))
        #expect(sheet.flowPlan?.conflict?.existing.id == first.id)
        let copy = try #require(await sheet.perform())
        #expect(copy.slug == "evening_2")
        #expect(model.openFlowID == copy.id)
        await model.stop()
        await runtime.stop()
    }

    @Test("isFlowDocument tells a whole document from a fragment and refuses oversized text")
    func classification() throws {
        let document = ImportFixtures.document()
        #expect(try ImportPlan.isFlowDocument(ImportFixtures.data(document)))
        let fragment = try ClipboardFragment(actions: document.actions, edges: document.edges).encoded()
        #expect(!ImportPlan.isFlowDocument(Data(fragment.utf8)))
        #expect(!ImportPlan.isFlowDocument(Data("[]".utf8)))
        #expect(!ImportPlan.isFlowDocument(Data(#"{"format":"sereno.dashboard","flow":{}}"#.utf8)))
        var huge = try ImportFixtures.data(document)
        huge.append(Data(repeating: UInt8(ascii: " "), count: ImportPlan.maxFileBytes))
        #expect(!ImportPlan.isFlowDocument(huge))
    }
}
