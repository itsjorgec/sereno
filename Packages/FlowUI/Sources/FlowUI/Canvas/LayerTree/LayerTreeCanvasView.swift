// LayerTreeCanvasView — the renderer's `UIView`: hosts the layer tree and exposes nodes and ports to
// VoiceOver (DESIGN §11, PRD §11.12; ADR 0015 option A, task 2.5).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// The view `LayerTreeRenderer` draws into. Layers are not accessibility elements, so every node and port
    /// gets a `UIAccessibilityElement` whose frame is computed on demand from the renderer's current geometry
    /// and viewport; the elements are built the first time assistive technology asks for them.
    final class LayerTreeCanvasView: UIView {
        weak var renderer: LayerTreeRenderer?
        private var elements: [Any]?

        override var accessibilityElements: [Any]? {
            get {
                if elements == nil, let renderer {
                    elements = renderer.makeAccessibilityElements(container: self)
                }
                return elements
            }
            set { elements = newValue }
        }
    }

    /// One node or port for VoiceOver (DESIGN §11): nodes are labelled "<name>, <type>, <status>" with the
    /// subtitle as value; ports "<port> output of <name>".
    final class CanvasAccessibilityElement: UIAccessibilityElement {
        private weak var renderer: LayerTreeRenderer?
        private let nodePosition: Int
        private let port: PortKey?

        init(container: UIView, renderer: LayerTreeRenderer, node position: Int, port: PortKey?) {
            self.renderer = renderer
            nodePosition = position
            self.port = port
            super.init(accessibilityContainer: container)
        }

        override var accessibilityFrameInContainerSpace: CGRect {
            get { renderer?.accessibilityFrame(node: nodePosition, port: port) ?? .zero }
            set { _ = newValue }
        }
    }

    extension LayerTreeRenderer {
        func makeAccessibilityElements(container: UIView) -> [Any] {
            var elements: [Any] = []
            for (position, node) in nodes.enumerated() {
                let element = CanvasAccessibilityElement(
                    container: container,
                    renderer: self,
                    node: position,
                    port: nil
                )
                element.accessibilityLabel = "\(node.name), \(node.type.label), \(node.badge.rawValue)"
                element.accessibilityValue = node.subtitle
                element.accessibilityTraits = .button
                elements.append(element)
                var ports: [(PortKey, String)] = node.inputPort == nil ? [] : [(.input, "input of \(node.name)")]
                for port in node.outputPorts.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                    ports.append((.output(port), "\(port.rawValue) output of \(node.name)"))
                }
                for (key, label) in ports {
                    let portElement = CanvasAccessibilityElement(
                        container: container, renderer: self, node: position, port: key
                    )
                    portElement.accessibilityLabel = label
                    elements.append(portElement)
                }
            }
            return elements
        }

        /// The element's frame in view coordinates under the current viewport.
        func accessibilityFrame(node position: Int, port: PortKey?) -> CGRect {
            let node = nodes[position]
            let rect: CGRect = switch port {
            case nil:
                node.frame
            case .input:
                Self.portRect(node.inputPort)
            case let .output(output):
                Self.portRect(node.outputPorts[output])
            }
            return rect.applying(viewport.transform)
        }

        private static func portRect(_ center: CGPoint?) -> CGRect {
            guard let center else { return .zero }
            let half = CanvasGeometry.portHitSize / 2
            return CGRect(x: center.x - half, y: center.y - half, width: 2 * half, height: 2 * half)
        }
    }
#endif
