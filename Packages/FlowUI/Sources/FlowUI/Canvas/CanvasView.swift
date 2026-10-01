// CanvasView — the SwiftUI entry point of the canvas (ADR 0027 §4, DESIGN §12 #1): a `UIViewRepresentable`
// hosting a `CanvasController` that talks to the document through `CanvasHost`.

#if canImport(UIKit)
    import FlowEngine
    import SwiftUI
    import UIKit

    extension CanvasController: CanvasCommandTarget {}

    /// The canvas. The host owns the Flow and every edit; the view pushes `flow`, `selection` and
    /// `runOverlay` into the controller on each update (the renderer diffs, so unchanged values cost nothing).
    ///
    ///     CanvasView(host: document, flow: document.flow, selection: document.selection,
    ///                runOverlay: runs.overlay, options: $canvasOptions, commands: canvasCommands)
    public struct CanvasView: UIViewRepresentable {
        public let host: any CanvasHost
        public let flow: Flow
        public let selection: Set<Slug>
        public let runOverlay: CanvasRunOverlay?
        @Binding public var options: CanvasOptions
        public let commands: CanvasCommands?
        /// "Auto-layout ⇧⌥L" from the canvas menu (disabled when `nil`).
        public let onAutoLayout: (() -> Void)?

        public init(
            host: any CanvasHost,
            flow: Flow,
            selection: Set<Slug>,
            runOverlay: CanvasRunOverlay? = nil,
            options: Binding<CanvasOptions>,
            commands: CanvasCommands? = nil,
            onAutoLayout: (() -> Void)? = nil
        ) {
            self.host = host
            self.flow = flow
            self.selection = selection
            self.runOverlay = runOverlay
            _options = options
            self.commands = commands
            self.onAutoLayout = onAutoLayout
        }

        @MainActor
        public final class Coordinator {
            var controller: CanvasController?
            var setOptions: ((CanvasOptions) -> Void)?
        }

        public func makeCoordinator() -> Coordinator {
            Coordinator()
        }

        public func makeUIView(context: Context) -> CanvasContainerView {
            let controller = CanvasController(host: host, options: options)
            let coordinator = context.coordinator
            coordinator.controller = controller
            controller.onOptionsChange = { [weak coordinator] options in coordinator?.setOptions?(options) }
            attach(controller, coordinator: coordinator)
            return controller.containerView
        }

        public func updateUIView(_: CanvasContainerView, context: Context) {
            guard let controller = context.coordinator.controller else { return }
            attach(controller, coordinator: context.coordinator)
            if controller.options != options {
                controller.options = options
            }
            controller.apply(flow: flow)
            controller.apply(selection: selection)
            controller.apply(runOverlay: runOverlay)
        }

        private func attach(_ controller: CanvasController, coordinator: Coordinator) {
            let binding = $options
            coordinator.setOptions = { binding.wrappedValue = $0 }
            controller.autoLayoutHandler = onAutoLayout
            if let commands {
                commands.target = controller
                controller.onZoomChange = { [weak commands] scale in commands?.zoomDidChange(scale) }
            }
        }
    }

    #Preview("Canvas — sample Flow") {
        @Previewable @State var host = CanvasPreviewHost.sample()
        @Previewable @State var options = CanvasOptions()
        CanvasView(
            host: host,
            flow: host.flow,
            selection: host.selection,
            runOverlay: host.runOverlay,
            options: $options
        )
        .frame(width: 1000, height: 700)
    }

    #Preview("Canvas — run overlay") {
        @Previewable @State var host: CanvasPreviewHost = {
            let host = CanvasPreviewHost.sample()
            host.runFlow(from: "motion_detected")
            return host
        }()
        @Previewable @State var options = CanvasOptions()
        CanvasView(
            host: host,
            flow: host.flow,
            selection: host.selection,
            runOverlay: host.runOverlay,
            options: $options
        )
        .frame(width: 1000, height: 700)
    }
#endif
