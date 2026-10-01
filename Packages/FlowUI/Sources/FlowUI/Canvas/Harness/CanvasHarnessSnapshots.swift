// CanvasHarnessSnapshots — a self-check for the interactive harness: with `SERENO_CANVAS_SNAPSHOT_DIR=<name>`
// set, it walks the canvas through a few states (fit, selection, run overlay, level-of-detail, 150%, a selected
// edge) and writes a PNG of each to `<app tmp>/<name>/`, so the canvas can be reviewed without screen recording.

#if canImport(UIKit)
    import FlowEngine
    import Foundation
    import UIKit

    @MainActor
    enum CanvasHarnessSnapshots {
        static let environmentKey = "SERENO_CANVAS_SNAPSHOT_DIR"

        static func runIfRequested(view: UIView, controller: CanvasController, host: CanvasPreviewHost) {
            guard let path = ProcessInfo.processInfo.environment[environmentKey], !path.isEmpty else { return }
            // The app is sandboxed: the snapshots land in its temporary directory, under the given name.
            let name = URL(fileURLWithPath: path).lastPathComponent
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
            Task { @MainActor in
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? await Task.sleep(for: .milliseconds(1500))
                write(view, to: directory.appendingPathComponent("1-fit.png"))
                let order = host.flow.graph.topologicalOrder()
                if order.count > 2 {
                    host.setSelection([order[1]])
                    controller.apply(selection: host.selection)
                }
                controller.setHover(order.count > 3 ? .node(order[3]) : .none)
                try? await Task.sleep(for: .milliseconds(300))
                write(view, to: directory.appendingPathComponent("2-selected-hover.png"))
                host.runFlow(from: order.first)
                if var overlay = host.runOverlay, let last = order.last, let first = order.first {
                    overlay.nodes[last] = .init(
                        status: .failed, durationMilliseconds: 10004,
                        error: RunError(code: "http_timeout", message: "Request timed out after 10s")
                    )
                    overlay.nodes[first] = .init(status: .running)
                    controller.apply(runOverlay: overlay)
                }
                try? await Task.sleep(for: .milliseconds(300))
                write(view, to: directory.appendingPathComponent("3-run-overlay.png"))
                controller.apply(runOverlay: nil)
                controller.zoom(to: 0.3, animated: false)
                try? await Task.sleep(for: .milliseconds(800))
                write(view, to: directory.appendingPathComponent("4-lod-30.png"))
                controller.zoom(to: 1.5, animated: false)
                try? await Task.sleep(for: .milliseconds(900))
                write(view, to: directory.appendingPathComponent("5-zoom-150.png"))
                controller.fitToScreen(animated: false)
                // Task 6.14e: the selected edge (accent, 3 pt) next to a hovered one (accent, 2 pt).
                let edges = host.flow.edges
                if edges.count > 1 {
                    // Straight to the controller: a host round trip would re-apply the host's fake run overlay.
                    controller.apply(selectedEdge: edges[0])
                    controller.setHover(.edge(edges[1]))
                    try? await Task.sleep(for: .milliseconds(300))
                    write(view, to: directory.appendingPathComponent("6-edge-selected-hover.png"))
                    controller.apply(selectedEdge: nil)
                    controller.setHover(.none)
                }
                FileHandle.standardError.write(Data("canvas harness: snapshots in \(directory.path)\n".utf8))
            }
        }

        private static func write(_ view: UIView, to url: URL) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
                view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
            }
            try? image.pngData()?.write(to: url)
        }
    }
#endif
