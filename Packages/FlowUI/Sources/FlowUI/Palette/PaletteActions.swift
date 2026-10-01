// PaletteActions — what choosing a palette row does. Adding goes through `EditorDocument.choosePaletteItem` so the
// anchor, auto-connect, insert-into-edge and D-10 cascade behave exactly as before; everything else closes the
// palette first.

import FlowEngine
import Foundation

@MainActor
enum PaletteActions {
    /// How long a freshly opened Flow gets to mount its canvas before find centres on a node.
    static let canvasMountDelay: Duration = .milliseconds(250)

    static func perform(
        _ choice: PaletteChoice,
        document: EditorDocument,
        model: AppModel?,
        relay: MenuActionRelay = .shared
    ) {
        switch choice {
        case let .addAction(type):
            document.choosePaletteItem(type)
        case let .openFlow(id):
            document.paletteRequest = nil
            model?.open(id)
        case .openDevices:
            document.paletteRequest = nil
            model?.selectedSection = .devices
        case let .command(command):
            document.paletteRequest = nil
            relay.perform(command)
        case let .selectNode(slug):
            document.paletteRequest = nil
            document.select(andCenter: slug)
        case let .openNode(flowID, slug):
            document.paletteRequest = nil
            guard let model else { return }
            if model.openFlowID == flowID {
                document.select(andCenter: slug)
                return
            }
            model.open(flowID)
            Task { @MainActor [weak model] in
                try? await Task.sleep(for: canvasMountDelay)
                model?.document?.select(andCenter: slug)
            }
        }
    }
}
