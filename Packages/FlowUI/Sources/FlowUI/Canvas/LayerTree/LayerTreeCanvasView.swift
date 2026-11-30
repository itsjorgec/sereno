// LayerTreeCanvasView — the renderer's `UIView`: hosts the layer tree and exposes nodes and ports to
// VoiceOver (DESIGN §11, PRD §11.12).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// The view `LayerTreeRenderer` draws into. Layers are not accessibility elements, so every node and port
    /// gets a `UIAccessibilityElement` whose frame is computed on demand from the renderer's current geometry
    /// and viewport; the elements are built the first time assistive technology asks for them and rebuilt
    /// after the scene changes. `decorate` lets the controller add custom actions (the node menu).
    final class LayerTreeCanvasView: UIView {
        weak var renderer: LayerTreeRenderer?
        var decorate: ((CanvasAccessibilityElement) -> Void)?
        /// The selected edge's label ("edge from Lamp to Notify, selected"); the controller knows the names.
        var edgeLabel: ((Edge) -> String)?
        private var elements: [Any]?

        override func layoutSubviews() {
            super.layoutSubviews()
            renderer?.initializeDetailIfNeeded()
        }

        override var accessibilityElements: [Any]? {
            get {
                if elements == nil, let renderer {
                    let built = renderer.makeAccessibilityElements(container: self)
                    for element in built {
                        decorate?(element)
                    }
                    var all: [Any] = built
                    if let edge = renderer.selectedEdge {
                        let element = CanvasEdgeAccessibilityElement(container: self, renderer: renderer, edge: edge)
                        element.accessibilityLabel = edgeLabel?(edge) ?? "edge, selected"
                        element.accessibilityTraits = [.button, .selected]
                        all.append(element)
                    }
                    elements = all
                }
                return elements
            }
            set { elements = newValue }
        }

        func invalidateAccessibilityElements() {
            guard elements != nil else { return }
            elements = nil
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .layoutChanged, argument: nil)
            }
        }

        /// The element for a node (the keyboard-selection focus target, DESIGN §11).
        func element(for slug: Slug) -> CanvasAccessibilityElement? {
            accessibilityElements?.lazy.compactMap { $0 as? CanvasAccessibilityElement }
                .first { $0.slug == slug && $0.port == nil }
        }
    }

    /// One node or port for VoiceOver (DESIGN §11): nodes are labelled "<name>, <type>, <status>" with the
    /// whole subtitle as value (D-93); ports "<port> output of <name>".
    final class CanvasAccessibilityElement: UIAccessibilityElement {
        private weak var renderer: LayerTreeRenderer?
        let slug: Slug
        let port: CanvasPortKey?

        init(container: UIView, renderer: LayerTreeRenderer, slug: Slug, port: CanvasPortKey?) {
            self.renderer = renderer
            self.slug = slug
            self.port = port
            super.init(accessibilityContainer: container)
        }

        override var accessibilityFrameInContainerSpace: CGRect {
            get { renderer?.accessibilityFrame(slug: slug, port: port) ?? .zero }
            set { _ = newValue }
        }
    }

    /// The selected edge for VoiceOver (task 6.14e): framed to the edge's bounds under the current viewport.
    final class CanvasEdgeAccessibilityElement: UIAccessibilityElement {
        private weak var renderer: LayerTreeRenderer?
        let edge: Edge

        init(container: UIView, renderer: LayerTreeRenderer, edge: Edge) {
            self.renderer = renderer
            self.edge = edge
            super.init(accessibilityContainer: container)
        }

        override var accessibilityFrameInContainerSpace: CGRect {
            get {
                guard let renderer, let bounds = renderer.edgeSet.bounds(of: edge) else { return .zero }
                return bounds.applying(renderer.viewport.transform)
            }
            set { _ = newValue }
        }
    }

    extension LayerTreeRenderer {
        /// "<name>, <type>, <status>" (DESIGN §11); the status is the badge's.
        static func accessibilityLabel(_ node: CanvasNode) -> String {
            let status = switch node.badge {
            case .never: "never run"
            case .ok: "succeeded"
            case .error: "failed"
            case .running: "running"
            case .waiting: "waiting for an answer"
            }
            return "\(node.name), \(node.type.label), \(node.enabled ? status : "disabled, \(status)")"
        }

        func makeAccessibilityElements(container: UIView) -> [CanvasAccessibilityElement] {
            var elements: [CanvasAccessibilityElement] = []
            for node in nodes {
                let element = CanvasAccessibilityElement(
                    container: container,
                    renderer: self,
                    slug: node.slug,
                    port: nil
                )
                element.accessibilityLabel = Self.accessibilityLabel(node)
                // The whole line with the warning in words, never the shortened one (D-93).
                let spoken = node.subtitleLine.spokenText
                element.accessibilityValue = node.footer.map { "\(spoken). \($0)" } ?? spoken
                element.accessibilityTraits = selection.contains(node.slug) ? [.button, .selected] : .button
                elements.append(element)
                var ports: [(CanvasPortKey, String)] = node.inputPort == nil ? [] : [(.input, "input of \(node.name)")]
                for port in node.outputPorts.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                    ports.append((.output(port), "\(port.rawValue) output of \(node.name)"))
                }
                for (key, label) in ports {
                    let portElement = CanvasAccessibilityElement(
                        container: container, renderer: self, slug: node.slug, port: key
                    )
                    portElement.accessibilityLabel = label
                    elements.append(portElement)
                }
            }
            return elements
        }

        /// The element's frame in view coordinates under the current viewport.
        func accessibilityFrame(slug: Slug, port: CanvasPortKey?) -> CGRect {
            guard let node = currentNode(slug) else { return .zero }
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
