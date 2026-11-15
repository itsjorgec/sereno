// ShellKeyCommandsTests — the bare ⎋ / ↩ buttons stand aside while a ⌘K palette is up in either home, so the
// palette's own ⎋ (`PaletteOverlay`) is the window's only ⎋ key command. The views themselves are not unit-testable
// here (no Catalyst host); this covers the condition that decides whether the buttons exist.

@testable import FlowUI
import Foundation
import Testing

@Suite("Shell key commands")
@MainActor
struct ShellKeyCommandsTests {
    @Test("no palette: the bare keys are mounted")
    func noPalette() {
        #expect(!ShellKeyCommands.isPalettePresented(document: nil, model: nil))
    }

    @Test("a palette on the open document, on the model, or both removes the bare keys")
    func paletteInEitherHome() {
        #expect(ShellKeyCommands.isPalettePresented(document: PaletteRequest(), model: nil))
        #expect(ShellKeyCommands.isPalettePresented(document: nil, model: PaletteRequest()))
        #expect(ShellKeyCommands.isPalettePresented(document: PaletteRequest(), model: PaletteRequest()))
    }

    @Test("dismissing the palette (both requests cleared) brings the bare keys back")
    func dismissRestores() throws {
        let document = try UITest.document()
        let launcher = PaletteLauncher()
        document.paletteRequest = PaletteRequest()
        launcher.request = PaletteRequest()
        #expect(ShellKeyCommands.isPalettePresented(document: document.paletteRequest, model: launcher.request))
        document.paletteRequest = nil
        launcher.request = nil
        #expect(!ShellKeyCommands.isPalettePresented(document: document.paletteRequest, model: launcher.request))
    }

    @Test("the bare ? stands down while a section search, the Data search or a header menu takes typing")
    func helpKeyStandsDownForTextEntry() {
        let entry = TextEntryFocus()
        #expect(ShellKeyCommands.isHelpKeyEnabled(isEditingText: false, textEntry: entry), "nothing typed: ? opens")
        #expect(!ShellKeyCommands.isHelpKeyEnabled(isEditingText: true, textEntry: entry), "sidebar / inspector")
        let search = UUID()
        let menu = UUID()
        entry.set(search, holding: true)
        #expect(!ShellKeyCommands.isHelpKeyEnabled(isEditingText: false, textEntry: entry), "a search field")
        entry.set(menu, holding: true)
        entry.set(search, holding: false)
        #expect(!ShellKeyCommands.isHelpKeyEnabled(isEditingText: false, textEntry: entry), "the menu still holds it")
        entry.set(menu, holding: false)
        entry.set(menu, holding: false)
        #expect(ShellKeyCommands.isHelpKeyEnabled(isEditingText: false, textEntry: entry), "every holder gone: ? opens")
    }

    @Test("⌘V imports a pasted Flow only in Flows with no Flow open, nothing typing and no sheet up (D-122)")
    func pasteFlowKeyRule() {
        let entry = TextEntryFocus()
        func enabled(
            section: AppSection = .flows, hasDocument: Bool = false, isEditingText: Bool = false,
            isBlocked: Bool = false
        ) -> Bool {
            ShellKeyCommands.isPasteFlowKeyEnabled(
                section: section, hasDocument: hasDocument, isEditingText: isEditingText, textEntry: entry,
                isBlocked: isBlocked
            )
        }
        #expect(enabled(), "the empty state: ⌘V opens the import sheet")
        #expect(!enabled(hasDocument: true), "an open Flow's canvas owns paste:")
        #expect(!enabled(isEditingText: true), "the sidebar search or a rename keeps its own ⌘V")
        #expect(!enabled(isBlocked: true), "a sheet, prompt or palette is up (the import sheet included)")
        for section in AppSection.allCases where section != .flows {
            #expect(!enabled(section: section), "\(section) has its own fields and tables")
        }
        let search = UUID()
        entry.set(search, holding: true)
        #expect(!enabled(), "a section search field is typing")
        entry.set(search, holding: false)
        #expect(enabled())
    }

    @Test("⌘V imports a pasted dashboard only on the Dashboards list page, nothing typing, no sheet up (D-127)")
    func pasteDashboardKeyRule() {
        let entry = TextEntryFocus()
        func enabled(
            section: AppSection = .dashboards, route: DashboardRoute = .list, isEditingText: Bool = false,
            isBlocked: Bool = false
        ) -> Bool {
            ShellKeyCommands.isPasteDashboardKeyEnabled(
                section: section, route: route, isEditingText: isEditingText, textEntry: entry, isBlocked: isBlocked
            )
        }
        #expect(enabled(), "the list page: ⌘V opens the import sheet")
        #expect(!enabled(route: .open("home")), "an open dashboard has no paste")
        #expect(!enabled(isEditingText: true))
        #expect(!enabled(isBlocked: true), "a list sheet, the import sheet or the palette is up")
        for section in AppSection.allCases where section != .dashboards {
            #expect(!enabled(section: section), "\(section)")
        }
        let search = UUID()
        entry.set(search, holding: true)
        #expect(!enabled(), "the list's search field keeps its own ⌘V")
        entry.set(search, holding: false)
        #expect(enabled())
        // The Flows key and the dashboards key never exist at once.
        for section in AppSection.allCases {
            let flows = ShellKeyCommands.isPasteFlowKeyEnabled(
                section: section, hasDocument: false, isEditingText: false, textEntry: entry, isBlocked: false
            )
            #expect(!(flows && enabled(section: section)))
        }
    }
}
