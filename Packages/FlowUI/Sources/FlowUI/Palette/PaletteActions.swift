// PaletteActions — what choosing a palette row does. Adding goes through `EditorDocument.choosePaletteItem` so the
// anchor, auto-connect, insert-into-edge and D-10 cascade behave exactly as before; everything else closes the
// palette first.

import DocsKit
import FlowEngine
import Foundation

@MainActor
enum PaletteActions {
    /// Chooses a row. `document` is the open Flow (document mode) or `nil` (model mode); either way the request
    /// that showed the palette is cleared first, except for an add, which clears it itself.
    static func perform(
        _ choice: PaletteChoice,
        document: EditorDocument?,
        model: AppModel?,
        relay: MenuActionRelay = .shared
    ) {
        if case let .addAction(type) = choice {
            document?.choosePaletteItem(type)
            model?.palette.request = nil
            return
        }
        document?.paletteRequest = nil
        model?.palette.request = nil
        switch choice {
        case .addAction:
            break
        case let .openFlow(id):
            openFlow(id, model: model)
        case .openDevices:
            model?.selectedSection = .devices
        case let .command(command):
            relay.perform(command)
        case let .selectNode(slug):
            document?.select(andCenter: slug)
        case let .switchHome(home):
            model?.selectHome(home)
        case let .openDoc(pageID, anchor):
            model?.showDocs(DocRoute(pageID: pageID, anchor: anchor))
        case let .openNode(flowID, slug):
            openFlow(flowID, model: model)
            // The canvas applies the request when it can: now if mounted, else once it has laid out.
            model?.document?.select(andCenter: slug)
        }
    }

    private static func openFlow(_ id: FlowID, model: AppModel?) {
        guard let model else { return }
        model.open(id)
        model.selectedSection = .flows
    }
}
