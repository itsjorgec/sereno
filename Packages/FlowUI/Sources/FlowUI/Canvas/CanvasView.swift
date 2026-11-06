// CanvasView — the SwiftUI entry point of the canvas (ADR 0027 §4, DESIGN §12 #1): a `UIViewRepresentable`
// hosting a `CanvasController` that talks to the document through `CanvasHost`.

#if canImport(UIKit)
    import FlowEngine
    import SwiftUI
    import UIKit

    extension CanvasController: CanvasCommandTarget {}

    /// The canvas. The host owns the Flow and every edit; the view pushes `flow`, `selection`, the host's
    /// `selectedEdge` and `runOverlay` into the controller on each update (the renderer diffs, so unchanged values
    /// cost nothing).
    ///
    ///     CanvasView(host: document, flow: document.flow, selection: document.selection,
    ///                runOverlay: runs.overlay, options: $canvasOptions, commands: canvasCommands)
    public struct CanvasView: UIViewRepresentable {
        public let host: any CanvasHost
        public let flow: Flow
        public let selection: Set<Slug>
        public let runOverlay: CanvasRunOverlay?
        /// Device names for node text (D-93).
        public let deviceNames: CanvasDeviceNames
        @Binding public var options: CanvasOptions
        public let commands: CanvasCommands?
        /// "Auto-layout ⇧⌥L" from the canvas menu; `nil` runs `host.autoLayout(nil)`.
        public let onAutoLayout: (() -> Void)?

        public init(
            host: any CanvasHost,
            flow: Flow,
            selection: Set<Slug>,
            runOverlay: CanvasRunOverlay? = nil,
            deviceNames: CanvasDeviceNames = .notLoaded,
            options: Binding<CanvasOptions>,
            commands: CanvasCommands? = nil,
            onAutoLayout: (() -> Void)? = nil
        ) {
            self.host = host
            self.flow = flow
            self.selection = selection
            self.runOverlay = runOverlay
            self.deviceNames = deviceNames
            _options = options
            self.commands = commands
            self.onAutoLayout = onAutoLayout
        }

        @MainActor
        public final class Coordinator {
            var controller: CanvasController?
            var setOptions: ((CanvasOptions) -> Void)?
            /// The binding's value as last pushed into the controller, so an unchanged binding never overwrites an
            /// options change the canvas or the View menu made.
            var syncedOptions = CanvasOptions()
            var tracking: Task<Void, Never>?
            /// The last centre request applied, so a request is applied once.
            var appliedCenterToken = 0
        }

        public func makeCoordinator() -> Coordinator {
            Coordinator()
        }

        public func makeUIView(context: Context) -> CanvasContainerView {
            let initial = host.storedCanvasOptions ?? options
            let controller = CanvasController(host: host, options: initial, deviceNames: deviceNames)
            let coordinator = context.coordinator
            coordinator.controller = controller
            coordinator.syncedOptions = options
            controller.onOptionsChange = { [weak coordinator, host] options in
                coordinator?.setOptions?(options)
                host.optionsChanged(options)
            }
            attach(controller, coordinator: coordinator)
            observe(controller, coordinator: coordinator)
            if initial != options {
                // The persisted options win over the shell's default; publish them to the binding off this pass.
                let binding = $options
                Task { @MainActor in binding.wrappedValue = initial }
            }
            return controller.containerView
        }

        public func updateUIView(_: CanvasContainerView, context: Context) {
            guard let controller = context.coordinator.controller else { return }
            attach(controller, coordinator: context.coordinator)
            if options != context.coordinator.syncedOptions {
                context.coordinator.syncedOptions = options
                if controller.options != options {
                    controller.options = options
                }
            }
            controller.apply(flow: flow)
            controller.apply(selection: selection)
            controller.apply(selectedEdge: host.selectedEdge)
            controller.apply(runOverlay: runOverlay)
            controller.apply(deviceNames: deviceNames)
        }

        private func attach(_ controller: CanvasController, coordinator: Coordinator) {
            let binding = $options
            coordinator.setOptions = { [weak coordinator] options in
                coordinator?.syncedOptions = options
                binding.wrappedValue = options
            }
            controller.autoLayoutHandler = onAutoLayout ?? { [host] in host.autoLayout(nil) }
            if let commands {
                commands.target = controller
                controller.onZoomChange = { [weak commands] scale in commands?.zoomDidChange(scale) }
            }
        }

        /// The View menu's option toggles and find's "centre on node" reach the canvas as the document's
        /// `canvasOptionsVersion` and `centerRequest` (`EditorDocument+Palette`). A centre request that arrives
        /// before the canvas has laid out (a Flow opened by cross-Flow find) stays pending and is retried briefly.
        private func observe(_ controller: CanvasController, coordinator: Coordinator) {
            guard let document = host as? EditorDocument else { return }
            coordinator.tracking = Task { @MainActor [weak controller, weak coordinator] in
                while !Task.isCancelled {
                    guard let controller, let coordinator else { return }
                    let changed = AsyncStream<Void> { continuation in
                        withObservationTracking {
                            _ = document.canvasOptionsVersion
                            _ = document.centerRequest
                        } onChange: {
                            continuation.yield()
                            continuation.finish()
                        }
                    }
                    if let stored = document.storedCanvasOptions, stored != controller.options {
                        controller.options = stored
                        coordinator.setOptions?(stored)
                    }
                    if let request = document.centerRequest, request.token != coordinator.appliedCenterToken {
                        await Self.center(controller, on: request.slug)
                        coordinator.appliedCenterToken = request.token
                    }
                    for await _ in changed {
                        break
                    }
                }
            }
        }

        /// Centres once the canvas has a size and the node is drawn (up to about two seconds).
        private static func center(_ controller: CanvasController, on slug: Slug) async {
            for _ in 0 ..< 40 {
                let size = controller.canvasSize
                if size.width > 0, size.height > 0, controller.renderer.nodeFrame(slug) != nil {
                    controller.center(on: slug, animated: true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }

        public static func dismantleUIView(_: CanvasContainerView, coordinator: Coordinator) {
            coordinator.tracking?.cancel()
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
