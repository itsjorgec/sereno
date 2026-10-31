// ShellKeyCommandsTests — the bare ⎋ / ↩ buttons stand aside while a ⌘K palette is up in either home, so the
// palette's own ⎋ (`PaletteOverlay`) is the window's only ⎋ key command. The views themselves are not unit-testable
// here (no Catalyst host); this covers the condition that decides whether the buttons exist.

@testable import FlowUI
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
}
