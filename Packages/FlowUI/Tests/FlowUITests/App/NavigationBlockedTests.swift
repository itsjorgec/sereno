// NavigationBlockedTests — Back and Forward stand down while the import sheet is up (D-101). The sheet is shown by
// `ImportSlot` exactly while `AppModel.pendingImport` is set: every way it closes (Cancel, a finished import, a
// dismissal, a file that cannot be read) clears that URL, so the URL is the flag.

import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Back and Forward under the import and Credentials sheets (D-101)", .timeLimit(.minutes(1)))
@MainActor
struct NavigationBlockedTests {
    @Test func theImportSheetStandsBackAndForwardDownUntilItCloses() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        #expect(!model.isNavigationBlocked)
        let url = try ImportFixtures.file(ImportFixtures.data(ImportFixtures.document()))
        model.importFile(url)
        #expect(model.isNavigationBlocked, "waiting for the sheet")
        // The sheet has its model (what `ImportSlot` presents): still blocked.
        let sheet = try #require(await model.makeImportModel(for: url))
        #expect(model.pendingImport == url)
        #expect(model.isNavigationBlocked, "the sheet is up")
        sheet.cancel()
        #expect(!model.isNavigationBlocked, "the sheet closed")
        await model.stop()
        await runtime.stop()
    }

    @Test func aFileThatCannotBeReadDoesNotLeaveThemOff() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        let url = try ImportFixtures.file(Data("not json".utf8))
        model.importFile(url)
        #expect(await model.makeImportModel(for: url) == nil)
        #expect(!model.isNavigationBlocked)
        await model.stop()
        await runtime.stop()
    }

    @Test func aCredentialsSheetStandsBackAndForwardDownOnlyInThatSection() async throws {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try await ImportFixtures.model(runtime)
        let credentials = try CredentialsModel(
            secretStore: InMemorySecretStore(), repository: CredentialRepository(database: AppDatabase.inMemory())
        )
        model.selectedSection = .credentials
        #expect(!model.isNavigationBlocked, "no Credentials model yet")
        model.credentialsModel = credentials
        #expect(!model.isNavigationBlocked)
        credentials.isPresentingSheet = true
        #expect(model.isNavigationBlocked, "a Credentials sheet is up")
        #expect(model.backPlace == nil && model.forwardPlace == nil)
        model.selectedSection = .flows
        #expect(!model.isNavigationBlocked, "the flag belongs to the Credentials section only")
        model.selectedSection = .credentials
        credentials.isPresentingSheet = false
        #expect(!model.isNavigationBlocked, "the sheet closed")
        await model.stop()
        await runtime.stop()
    }
}
