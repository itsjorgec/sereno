// NavigationBlockerTests — dialogs kept in view state (the Test action sheet, the Delete Flow confirmation, the
// Delete panel alert) stand Back and Forward down through `AppModel.navigationBlocker` (D-101): each presenter holds
// a token while it is up, and a presenter that goes away gives its token back.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Back and Forward under view-owned dialogs (D-101)", .timeLimit(.minutes(1)))
@MainActor
struct NavigationBlockerTests {
    private func makeApp() throws -> AppModel {
        try AppModel(
            runtime: UITest.runtime(), defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
    }

    @Test("a dialog up in any section turns Back and Forward off; both come back when it closes")
    func dialogBlocks() async throws {
        let app = try makeApp()
        app.selectedSection = .credentials
        try await UITest.waitUntil("Credentials recorded") { app.navigation.current == .credentials }
        #expect(app.backPlace == .flow(nil))
        let sheet = UUID()
        app.navigationBlocker.set(sheet, presenting: true)
        #expect(app.isNavigationBlocked)
        #expect(app.backPlace == nil && app.forwardPlace == nil)
        app.navigate(.back)
        #expect(app.selectedSection == .credentials, "⌘[ or a mouse button does not navigate under the dialog")
        app.selectedSection = .flows
        #expect(app.isNavigationBlocked, "not tied to one section: the presenter owns its token")
        app.navigationBlocker.set(sheet, presenting: false)
        #expect(!app.isNavigationBlocked)
    }

    @Test("two presenters: off until both have closed; closing twice is harmless")
    func tokensCount() throws {
        let app = try makeApp()
        let alert = UUID()
        let dialog = UUID()
        app.navigationBlocker.set(alert, presenting: true)
        app.navigationBlocker.set(dialog, presenting: true)
        app.navigationBlocker.set(alert, presenting: false)
        #expect(app.isNavigationBlocked)
        app.navigationBlocker.set(alert, presenting: false)
        app.navigationBlocker.set(dialog, presenting: false)
        #expect(!app.isNavigationBlocked)
    }
}
