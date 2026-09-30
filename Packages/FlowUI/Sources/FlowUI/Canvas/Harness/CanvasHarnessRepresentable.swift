// CanvasHarnessRepresentable — SwiftUI bridge for `CanvasHarnessView`: the interactive prototype picker
// (RootView) and the scripted perf run (ContentView, `--perf-canvas`).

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
            var loadedScene: (fixture: URL, scene: CanvasScene)?
            var installedRendererID: String?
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

        private func installInteractive(
            _ view: CanvasHarnessView,
            rendererID: String,
            fixture: URL,
            coordinator: Coordinator
        ) {
            if coordinator.loadedScene?.fixture != fixture {
                do {
                    coordinator.loadedScene = try (fixture, CanvasScene.load(from: fixture))
                } catch {
                    FileHandle.standardError.write(Data("canvas harness: cannot load \(fixture.path): \(error)\n".utf8))
                    return
                }
                coordinator.installedRendererID = nil
            }
            guard coordinator.installedRendererID != rendererID, let scene = coordinator.loadedScene?.scene,
                  let renderer = CanvasRenderers.make(identifier: rendererID, scene: scene)
            else { return }
            coordinator.installedRendererID = rendererID
            view.install(renderer, fitOnLayout: true)
            view.setNeedsLayout()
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
