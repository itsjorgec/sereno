// ImportModelTests — the Import entry points on AppModel and ImportModel.perform against a runtime on
// SimulatedBackend (ADR 0029 §1, D-39).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Import model", .timeLimit(.minutes(1)))
@MainActor
struct ImportModelTests {
    private func importModel(
        _ model: AppModel, _ document: FlowDocument = ImportFixtures.document()
    ) async throws -> ImportModel {
        let url = try ImportFixtures.file(ImportFixtures.data(document))
        model.importFile(url)
        return try #require(await model.makeImportModel(for: url))
    }

    // MARK: Entry points

    @Test("requestImport shows the panel; importFile sets the pending URL")
    func entryPoints() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        model.requestImport()
        #expect(model.showsImportPicker)
        let url = URL(filePath: "/tmp/a.flow.json")
        model.importFile(url)
        #expect(model.pendingImport == url)
        await model.stop()
        await runtime.stop()
    }

    @Test("a drop imports the first .json URL and refuses anything else")
    func drop() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        #expect(!model.importDropped([URL(filePath: "/tmp/a.csv")]))
        #expect(model.pendingImport == nil)
        let json = URL(filePath: "/tmp/b.flow.json")
        #expect(model.importDropped([URL(filePath: "/tmp/a.png"), json, URL(filePath: "/tmp/c.json")]))
        #expect(model.pendingImport == json)
        await model.stop()
        await runtime.stop()
    }

    @Test("reading a file builds the plan from the hub's devices and the credential names")
    func readsFile() async throws {
        let runtime = try await ImportFixtures.runtime()
        let model = try await ImportFixtures.model(runtime)
        let sheet = try await importModel(model)
        let plan = try #require(sheet.flowPlan)
        #expect(plan.deviceRows.first { $0.ref == "hall_motion" }?.selection == DeviceFixtures.motion.id)
        #expect(plan.credentialRows == [ImportCredentialRow(name: "hub_token", present: true)])
        #expect(plan.conflict == nil)
        #expect(sheet.canImport)
        await model.stop()
        await runtime.stop()
    }

    @Test("an undecodable file shows a message and clears the pending import")
    func undecodable() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        let url = try ImportFixtures.file(Data("{ nope".utf8))
        model.importFile(url)
        #expect(await model.makeImportModel(for: url) == nil)
        #expect(model.pendingImport == nil)
        #expect(model.message?.hasPrefix("Could not import") == true)
        let missing = URL(filePath: "/nonexistent/x.flow.json")
        model.importFile(missing)
        #expect(await model.makeImportModel(for: missing) == nil)
        #expect(model.pendingImport == nil)
        await model.stop()
        await runtime.stop()
    }

    @Test("a backup file gives the backup notice, which cannot import, and Close clears it")
    func backup() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        let json = #"{"format":"sereno.backup","format_version":1,"flows":[{},{}]}"#
        let url = try ImportFixtures.file(Data(json.utf8), name: "backup.json")
        model.importFile(url)
        let sheet = try #require(await model.makeImportModel(for: url))
        #expect(sheet.plan == .backup(flowCount: 2))
        #expect(!sheet.canImport)
        #expect(await sheet.perform() == nil)
        sheet.cancel()
        #expect(model.pendingImport == nil)
        #expect(ImportText.backupMessage(flowCount: 2)
            == "This is a Sereno backup containing 2 Flows. Restoring a backup arrives in a later release.")
        await model.stop()
        await runtime.stop()
    }

    // MARK: perform

    @Test("Import saves the Flow disabled with the mapping, lists it, opens it and says so")
    func performNew() async throws {
        let runtime = try await ImportFixtures.runtime()
        let model = try await ImportFixtures.model(runtime)
        let sheet = try await importModel(model)
        sheet.select(DeviceFixtures.lamp.id, for: "lamp")
        let saved = try #require(await sheet.perform())
        #expect(!saved.enabled)
        #expect(saved.action("lamp")?.config["device_id"] == .string(DeviceFixtures.lamp.id.rawValue))
        #expect(model.flows.map(\.id) == [saved.id])
        #expect(model.openFlowID == saved.id)
        #expect(model.document?.flow.id == saved.id)
        #expect(model.message == "Imported 'Evening' (disabled)")
        #expect(model.pendingImport == nil)
        #expect(model.runSummaries[saved.id] == .never)
        #expect(sheet.error == nil)
        #expect(!sheet.isImporting)
        let status = await runtime.status
        #expect(status.enabledFlowCount == 0)
        #expect(status.registeredTriggers.isEmpty)
        await model.stop()
        await runtime.stop()
    }

    @Test("Import as copy beside a stored Flow gets a _2 slug")
    func performCopy() async throws {
        let runtime = try await ImportFixtures.runtime()
        let model = try await ImportFixtures.model(runtime)
        let first = try #require(await importModel(model).perform())
        let sheet = try await importModel(model)
        #expect(sheet.flowPlan?.conflict?.existing.id == first.id)
        #expect(sheet.resolution == .copy)
        let copy = try #require(await sheet.perform())
        #expect(copy.id != first.id)
        #expect(copy.slug == "evening_2")
        #expect(Set(model.flows.map(\.id)) == [first.id, copy.id])
        #expect(model.openFlowID == copy.id)
        await model.stop()
        await runtime.stop()
    }

    @Test("Replace over the open Flow keeps its id, bumps its version and reopens it with the new graph")
    func performReplaceOpen() async throws {
        let runtime = try await ImportFixtures.runtime()
        let model = try await ImportFixtures.model(runtime)
        var smaller = ImportFixtures.document()
        smaller.actions.removeLast()
        smaller.edges.removeLast()
        let first = try #require(await importModel(model, smaller).perform())
        #expect(model.openFlowID == first.id)
        let sheet = try await importModel(model, ImportFixtures.document(name: "Evening v2"))
        #expect(sheet.flowPlan?.conflict?.diff.actionsAdded == ["call"])
        sheet.resolution = .replace
        let saved = try #require(await sheet.perform())
        #expect(saved.id == first.id)
        #expect(saved.version == first.version + 1)
        #expect(model.flows.count == 1)
        #expect(model.document?.flow.name == "Evening v2")
        #expect(model.document?.flow.actions.map(\.slug) == ["motion", "lamp", "call"])
        #expect(model.message == "Imported 'Evening v2' (disabled)")
        try await Task.sleep(for: .milliseconds(30))
        let stored = try #require(try await runtime.flowRepository?.flow(id: first.id))
        #expect(stored.name == "Evening v2", "the closed editor must not save the old graph back")
        await model.stop()
        await runtime.stop()
    }

    @Test("a blocked plan cannot import")
    func blocked() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        let sheet = try await importModel(model, ImportFixtures.document(extraEdges: [Edge(from: "call", to: "x")]))
        #expect(sheet.flowPlan?.blocked == true)
        #expect(!sheet.canImport)
        #expect(await sheet.perform() == nil)
        #expect(model.flows.isEmpty)
        #expect(model.pendingImport != nil)
        await model.stop()
        await runtime.stop()
    }

    @Test("a runtime failure keeps the sheet open with the error")
    func failure() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        let sheet = try await importModel(model)
        await runtime.stop()
        #expect(await sheet.perform() == nil)
        #expect(sheet.error?.hasPrefix("Could not import the Flow") == true)
        #expect(model.pendingImport != nil)
        #expect(!sheet.isImporting)
        await model.stop()
    }
}
