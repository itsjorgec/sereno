// CanvasController+Drags — node drag with snap, alignment guides and splice; connection drag with
// valid-target emphasis and a live preview; marquee selection (DESIGN §5; the mockup's `startNodeDrag`,
// `startConnect`, `startMarquee`).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    struct NodeDragState {
        var anchor: Slug
        var origins: [Slug: CGPoint]
        var startCanvas: CGPoint
        var moved = false
        /// Frames of every node not being dragged (alignment guides).
        var statics: [CGRect]
        /// The dragged selection's bounding box at the start.
        var bounds: CGRect
        var spliceTarget: Edge?
        var positions: [Slug: CGPoint] = [:]
    }

    struct ConnectionDragState {
        var source: CanvasPortRef
        var forcePalette: Bool
        var candidates: Set<Slug>
        var target: Slug?
        var nearest: Slug?
    }

    struct MarqueeState {
        var start: CGPoint
        var base: Set<Slug>
    }

    extension CanvasController {
        // MARK: Node drag

        func beginNodeDrag(_ slug: Slug, at viewPoint: CGPoint) {
            if !selection.contains(slug) {
                select([slug])
            }
            var origins: [Slug: CGPoint] = [:]
            var bounds = CGRect.null
            for picked in selection {
                if let frame = renderer.nodeFrame(picked) {
                    origins[picked] = frame.origin
                    bounds = bounds.union(frame)
                }
            }
            let statics = renderer.currentNodes.filter { origins[$0.slug] == nil }.map(\.frame)
            nodeDrag = NodeDragState(
                anchor: slug, origins: origins, startCanvas: canvasPoint(viewPoint), statics: statics, bounds: bounds
            )
            setHover(.none)
        }

        func updateNodeDrag(_ gesture: UIPanGestureRecognizer, at viewPoint: CGPoint) {
            guard var drag = nodeDrag else { return }
            switch gesture.state {
            case .began, .changed:
                let current = canvasPoint(viewPoint)
                var delta = CGVector(dx: current.x - drag.startCanvas.x, dy: current.y - drag.startCanvas.y)
                let scale = renderer.viewport.scale
                if !drag.moved {
                    guard max(abs(delta.dx), abs(delta.dy)) * scale >= CanvasInteractionMetrics.dragThreshold else {
                        return
                    }
                    drag.moved = true
                    renderer.setDragging(Set(drag.origins.keys))
                }
                let bypass = gesture.modifierFlags.contains(.alternate)
                var guides: [CanvasGuide] = []
                if !bypass {
                    if options.snapToGrid, let anchor = drag.origins[drag.anchor] {
                        delta = CanvasSnap.snappedDelta(delta, anchor: anchor)
                    }
                    let moving = drag.bounds.offsetBy(dx: delta.dx, dy: delta.dy)
                    let aligned = CanvasAlignment.align(
                        moving: moving, statics: drag.statics, threshold: CanvasAlignment.threshold(forScale: scale)
                    )
                    delta.dx += aligned.adjustment.dx
                    delta.dy += aligned.adjustment.dy
                    guides = aligned.guides
                }
                drag.positions = drag.origins.mapValues {
                    CGPoint(x: ($0.x + delta.dx).rounded(), y: ($0.y + delta.dy).rounded())
                }
                renderer.moveNodes(drag.positions)
                drawGuides(guides)
                drag.spliceTarget = spliceTarget(for: drag)
                renderer.setEdgeHighlight(.spliceTarget, on: drag.spliceTarget)
                nodeDrag = drag
                host.moveActions(drag.positions.mapValues { Point(x: $0.x, y: $0.y) }, coalescing: true)
            case .ended:
                finishNodeDrag(drag, commit: true)
            default:
                finishNodeDrag(drag, commit: false)
            }
        }

        /// A node dragged alone whose centre is within 24 pt of an edge (DESIGN §5 "Insert between").
        private func spliceTarget(for drag: NodeDragState) -> Edge? {
            guard drag.origins.count == 1, let frame = renderer.nodeFrame(drag.anchor) else { return nil }
            let target = CanvasSplice.target(
                center: CGPoint(x: frame.midX, y: frame.midY), slug: drag.anchor, edges: renderer.currentEdges
            )
            guard let target, let action = flow.action(drag.anchor), action.type.hasInputPort,
                  !action.type.outputPorts.isEmpty
            else { return nil }
            return target
        }

        private func finishNodeDrag(_ drag: NodeDragState, commit: Bool) {
            nodeDrag = nil
            drawGuides([])
            renderer.setDragging([])
            renderer.setEdgeHighlight(.spliceTarget, on: nil)
            if drag.moved {
                let final = commit ? drag.positions : drag.origins
                if !commit {
                    renderer.moveNodes(drag.origins)
                }
                host.moveActions(final.mapValues { Point(x: $0.x, y: $0.y) }, coalescing: false)
                if commit, let edge = drag.spliceTarget {
                    host.splice(drag.anchor, into: edge)
                }
            }
            if let pending = pendingFlow {
                apply(flow: pending)
            }
        }

        /// 1 pt accent guide lines, in view space (DESIGN §5).
        private func drawGuides(_ guides: [CanvasGuide]) {
            let path = CGMutablePath()
            let viewport = renderer.viewport
            for guide in guides {
                switch guide.axis {
                case .vertical:
                    path.move(to: viewport.viewPoint(from: CGPoint(x: guide.position, y: guide.start)))
                    path.addLine(to: viewport.viewPoint(from: CGPoint(x: guide.position, y: guide.end)))
                case .horizontal:
                    path.move(to: viewport.viewPoint(from: CGPoint(x: guide.start, y: guide.position)))
                    path.addLine(to: viewport.viewPoint(from: CGPoint(x: guide.end, y: guide.position)))
                }
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            containerView.guidesLayer.path = guides.isEmpty ? nil : path
            CATransaction.commit()
        }

        // MARK: Connection drag

        func beginConnection(from source: CanvasPortRef, at _: CGPoint, gesture: UIPanGestureRecognizer) {
            let candidates = Set(CanvasMenuModel.validTargets(from: source, in: flow))
            connectionDrag = ConnectionDragState(
                source: source,
                forcePalette: gesture.modifierFlags.contains(.alternate),
                candidates: candidates
            )
            setHover(.none)
            applyConnectionEmphasis()
        }

        func updateConnection(_ gesture: UIPanGestureRecognizer, at viewPoint: CGPoint) {
            guard var drag = connectionDrag else { return }
            let point = canvasPoint(viewPoint)
            switch gesture.state {
            case .began, .changed:
                let radius = CanvasInteractionMetrics.connectCandidateRadius / renderer.viewport.scale
                var nearest: (distance: CGFloat, slug: Slug)?
                for slug in drag.candidates {
                    guard let input = renderer.portCenter(slug, .input) else { continue }
                    let distance = hypot(input.x - point.x, input.y - point.y)
                    if distance < radius, distance < nearest?.distance ?? .infinity {
                        nearest = (distance, slug)
                    }
                }
                let over = renderer.node(atCanvasPoint: point)
                drag.target = over.flatMap { drag.candidates.contains($0) ? $0 : nil }
                if drag.nearest != nearest?.slug || connectionDrag?.target != drag.target {
                    drag.nearest = nearest?.slug
                    connectionDrag = drag
                    applyConnectionEmphasis()
                }
                connectionDrag = drag
                drawPreview(from: drag.source, to: point)
            case .ended:
                finishConnection(drag, at: point, viewPoint: viewPoint)
            default:
                finishConnection(nil, at: point, viewPoint: viewPoint)
            }
        }

        private func applyConnectionEmphasis() {
            guard let drag = connectionDrag else {
                renderer.setPortEmphasis([:])
                renderer.setDropTarget(nil)
                return
            }
            var emphasis: [Slug: [CanvasPortKey: PortEmphasis]] = [:]
            for slug in drag.candidates {
                emphasis[slug] = [.input: slug == drag.nearest || slug == drag.target ? .active : .candidate]
            }
            emphasis[drag.source.slug, default: [:]][.output(drag.source.port)] = .active
            renderer.setPortEmphasis(emphasis)
            renderer.setDropTarget(drag.target)
        }

        /// Drop on a node body or input port connects; on empty canvas (or with ⌥) opens the palette there and
        /// auto-connects (DESIGN §5 "Connect").
        private func finishConnection(_ drag: ConnectionDragState?, at point: CGPoint, viewPoint: CGPoint) {
            connectionDrag = nil
            applyConnectionEmphasis()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            containerView.previewLayer.path = nil
            CATransaction.commit()
            guard let drag else { return }
            let hit = renderer.hitTest(viewPoint)
            let target: Slug? = switch hit {
            case let .inputPort(slug), let .node(slug): slug
            case let .outputPort(slug, _): slug
            case .edge, .none: nil
            }
            if let target, !drag.forcePalette {
                if drag.candidates.contains(target) {
                    host.connect(Edge(from: drag.source.slug, port: drag.source.port, to: target))
                }
                return
            }
            host.presentPalette(at: point, connectingFrom: drag.source)
        }

        /// The live bezier preview: accent, 4/4 dash (mockup `.temp-edge`), DESIGN §4 tangents.
        private func drawPreview(from source: CanvasPortRef, to point: CGPoint) {
            guard let start = renderer.portCenter(source.slug, .output(source.port)) else { return }
            let (control1, control2) = CanvasGeometry.edgeControlPoints(from: start, to: point)
            let viewport = renderer.viewport
            let path = CGMutablePath()
            path.move(to: viewport.viewPoint(from: start))
            path.addCurve(
                to: viewport.viewPoint(from: point),
                control1: viewport.viewPoint(from: control1),
                control2: viewport.viewPoint(from: control2)
            )
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            containerView.previewLayer.path = path
            CATransaction.commit()
        }

        // MARK: Marquee

        func beginMarquee(at viewPoint: CGPoint, additive: Bool) {
            marquee = MarqueeState(start: viewPoint, base: additive ? selection : [])
            if !additive {
                deselectAll()
            }
            setHover(.none)
        }

        /// 1 pt accent stroke, `accentSoft` fill; selects nodes intersecting it, live (DESIGN §5).
        func updateMarquee(_ gesture: UIPanGestureRecognizer, at viewPoint: CGPoint) {
            guard let state = marquee else { return }
            switch gesture.state {
            case .began, .changed:
                let rect = CGRect(
                    x: min(state.start.x, viewPoint.x), y: min(state.start.y, viewPoint.y),
                    width: abs(viewPoint.x - state.start.x), height: abs(viewPoint.y - state.start.y)
                )
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                containerView.marqueeLayer.path = CGPath(
                    roundedRect: rect,
                    cornerWidth: 2,
                    cornerHeight: 2,
                    transform: nil
                )
                CATransaction.commit()
                let canvasRect = CanvasMarquee.canvasRect(from: state.start, to: viewPoint, viewport: renderer.viewport)
                select(CanvasMarquee.selection(
                    in: canvasRect, nodes: renderer.nodes(intersecting: canvasRect), base: state.base
                ))
            default:
                marquee = nil
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                containerView.marqueeLayer.path = nil
                CATransaction.commit()
            }
        }
    }
#endif
