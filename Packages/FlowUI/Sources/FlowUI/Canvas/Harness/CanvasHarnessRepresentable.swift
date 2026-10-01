// CanvasHarnessRepresentable — SwiftUI bridge for `CanvasHarnessView`: the interactive canvas (the real
// `CanvasController` over a `CanvasPreviewHost` with the fixture, `scripts/perf-canvas.sh --interactive`) and
// the scripted perf run (ContentView, `--perf-canvas`).

#if canImport(UIKit)
    import Foundation
    import SwiftUI
    import UIKit

    public struct CanvasHarnessRepresentable: UIViewRepresentable {
        public enum Mode: Equatable {
            case interactive(rendererID: String, fixture: URL)
            case scripted(PerfCanvasLaunch)
        }

        public let mode: Mode

        public init(_ mode: Mode) {
            self.mode = mode
        }

        @MainActor
        public final class Coordinator {
            var driver: CanvasPerfDriver?
            var loadedFixture: URL?
            var host: CanvasPreviewHost?
        }

        public func makeCoordinator() -> Coordinator {
            Coordinator()
        }

        public func makeUIView(context _: Context) -> CanvasHarnessView {
            CanvasHarnessView()
        }

        public func updateUIView(_ view: CanvasHarnessView, context: Context) {
            switch mode {
            case let .interactive(rendererID, fixture):
                installInteractive(view, rendererID: rendererID, fixture: fixture, coordinator: context.coordinator)
            case let .scripted(launch):
                startScripted(view, launch: launch, coordinator: context.coordinator)
            }
        }

        /// The interactive harness shows the real canvas component (task 6.2): `CanvasController` over an
        /// in-memory `CanvasPreviewHost` loaded from the fixture. `rendererID` is kept for the launch contract;
        /// `layers` is the only renderer.
        private func installInteractive(
            _ view: CanvasHarnessView,
            rendererID _: String,
            fixture: URL,
            coordinator: Coordinator
        ) {
            guard coordinator.loadedFixture != fixture else { return }
            let host: CanvasPreviewHost
            do {
                host = try CanvasPreviewHost(contentsOf: fixture)
            } catch {
                FileHandle.standardError.write(Data("canvas harness: cannot load \(fixture.path): \(error)\n".utf8))
                return
            }
            coordinator.loadedFixture = fixture
            coordinator.host = host
            let controller = CanvasController(host: host)
            host.onChange = { [weak controller, weak host] in
                guard let controller, let host else { return }
                controller.apply(flow: host.flow)
                controller.apply(selection: host.selection)
                controller.apply(selectedEdge: host.selectedEdge)
                controller.apply(runOverlay: host.runOverlay)
            }
            controller.onOptionsChange = { [weak controller] options in controller?.options = options }
            view.install(controller: controller, title: "Canvas (\(fixture.lastPathComponent))")
            view.setNeedsLayout()
            CanvasHarnessSnapshots.runIfRequested(view: view, controller: controller, host: host)
        }

        private func startScripted(_ view: CanvasHarnessView, launch: PerfCanvasLaunch, coordinator: Coordinator) {
            guard coordinator.driver == nil else { return }
            do {
                let driver = try CanvasPerfDriver(container: view, launch: launch)
                coordinator.driver = driver
                driver.startAndExit()
            } catch {
                FileHandle.standardError.write(Data("perf-canvas: error: \(error)\n".utf8))
                exit(2)
            }
        }
    }
#endif
