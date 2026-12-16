// ShellCanvas — the canvas slot of the shell (ADR 0027 §4): mounts `CanvasView` over the open document, routes
// the toolbar's zoom requests to the canvas and reports the view size back for implicit placement (D-10).

import SwiftUI

#if canImport(UIKit)
    struct ShellCanvas: View {
        let document: EditorDocument
        let model: AppModel
        /// Device names for node text (D-93), kept by the shell so switching Flows never reloads them.
        let devices: CanvasDeviceDirectory
        @State private var commands = CanvasCommands()
        @State private var options = CanvasOptions()

        var body: some View {
            CanvasView(
                host: document,
                flow: document.flow,
                selection: document.selection,
                runOverlay: model.runOverlay,
                deviceNames: devices.names.with(approvalChannels: model.approvalChannelNames)
                    .with(commands: model.commandCatalog)
                    .with(listenFooters: document.webhookListen.canvasFooters),
                options: $options,
                commands: commands
            )
            .onGeometryChange(for: CGSize.self) { $0.size } action: { document.viewSize = $0 }
            .onChange(of: document.zoomRequest) { _, request in
                guard let request else { return }
                switch request.command {
                case .fit: commands.fitToScreen()
                case .actualSize: commands.zoom(to: 1)
                case .zoomIn: commands.zoomIn()
                case .zoomOut: commands.zoomOut()
                case let .scale(scale): commands.zoom(to: scale)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in model.importDropped(urls) }
        }
    }
#else
    /// `swift build` on plain macOS has no UIKit canvas; the text placeholder keeps the shell compiling.
    struct ShellCanvas: View {
        let document: EditorDocument
        let model: AppModel
        let devices: CanvasDeviceDirectory

        var body: some View {
            CanvasPlaceholder(document: document)
                .dropDestination(for: URL.self) { urls, _ in model.importDropped(urls) }
        }
    }
#endif
