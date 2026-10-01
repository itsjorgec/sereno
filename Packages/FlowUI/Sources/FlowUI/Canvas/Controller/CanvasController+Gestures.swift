// CanvasController+Gestures — DESIGN §5 pointer interactions: pan (scroll wheel / trackpad, space+drag,
// middle-drag), zoom (⌘+wheel, pinch; around the cursor), click / ⇧click, double-click, hover, and the
// tray drop target.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    extension CanvasController: UIGestureRecognizerDelegate, UIDropInteractionDelegate {
        func installInteractions() {
            let area = containerView.canvasArea

            let scroll = UIPanGestureRecognizer(target: self, action: #selector(handleScroll(_:)))
            scroll.allowedScrollTypesMask = .all
            scroll.allowedTouchTypes = []
            scroll.delegate = self
            area.addGestureRecognizer(scroll)

            let drag = UIPanGestureRecognizer(target: self, action: #selector(handlePointerDrag(_:)))
            drag.allowedTouchTypes = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
            drag.maximumNumberOfTouches = 1
            drag.delegate = self
            area.addGestureRecognizer(drag)

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            pinch.delegate = self
            area.addGestureRecognizer(pinch)

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.buttonMaskRequired = .primary
            area.addGestureRecognizer(tap)

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.buttonMaskRequired = .primary
            area.addGestureRecognizer(doubleTap)

            area.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
            area.addInteraction(UIContextMenuInteraction(delegate: self))
            let toolTips = UIToolTipInteraction()
            toolTips.delegate = self
            area.addInteraction(toolTips)
            area.addInteraction(UIDropInteraction(delegate: self))
        }

        public func gestureRecognizer(
            _: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            other is UIPinchGestureRecognizer
        }

        // MARK: Pan and zoom

        /// Plain wheel / two-finger scroll pans; ⌘+wheel zooms around the cursor (DESIGN §5).
        @objc func handleScroll(_ gesture: UIPanGestureRecognizer) {
            let area = containerView.canvasArea
            let translation = gesture.translation(in: area)
            gesture.setTranslation(.zero, in: area)
            if gesture.modifierFlags.contains(.command) {
                let factor = CGFloat(exp(Double(translation.y * CanvasInteractionMetrics.wheelZoomSensitivity)))
                applyViewport(renderer.viewport.zoomed(by: factor, around: gesture.location(in: area)))
            } else {
                applyViewport(renderer.viewport.panned(by: translation))
            }
            if gesture.state == .ended || gesture.state == .cancelled {
                scheduleViewportNotification(immediately: true)
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            let scale = gesture.scale
            gesture.scale = 1
            applyViewport(renderer.viewport.zoomed(by: scale, around: gesture.location(in: containerView.canvasArea)))
            if gesture.state == .ended || gesture.state == .cancelled {
                scheduleViewportNotification(immediately: true)
            }
        }

        /// Space+drag and middle-drag: the viewport follows the pointer.
        func handlePan(_ gesture: UIPanGestureRecognizer) {
            let translation = gesture.translation(in: containerView.canvasArea)
            switch gesture.state {
            case .began:
                panStart = renderer.viewport
                fallthrough
            case .changed:
                if let panStart {
                    applyViewport(panStart.panned(by: translation))
                }
            default:
                panStart = nil
                scheduleViewportNotification(immediately: true)
            }
        }

        // MARK: Primary-button drag

        /// Decides at `.began` what a pointer drag is (DESIGN §5): middle button or space held → pan; output
        /// port → connect (⌥ → palette); node → move the selection; anything else → marquee.
        @objc func handlePointerDrag(_ gesture: UIPanGestureRecognizer) {
            let area = containerView.canvasArea
            if gesture.state == .began {
                let location = gesture.location(in: area)
                let translation = gesture.translation(in: area)
                let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
                commitInlineEditor()
                if containerView.isSpaceDown || gesture.buttonMask.contains(.button(3)) {
                    panStart = renderer.viewport
                } else {
                    switch renderer.hitTest(start) {
                    case let .outputPort(slug, port):
                        beginConnection(from: CanvasPortRef(slug: slug, port: port), at: start, gesture: gesture)
                    case let .node(slug) where !gesture.modifierFlags.contains(.shift):
                        beginNodeDrag(slug, at: start)
                    case .inputPort:
                        break
                    default:
                        beginMarquee(at: start, additive: gesture.modifierFlags.contains(.shift))
                    }
                }
            }
            if panStart != nil {
                handlePan(gesture)
                return
            }
            let location = gesture.location(in: area)
            lastPointer = location
            if nodeDrag != nil {
                updateNodeDrag(gesture, at: location)
            } else if connectionDrag != nil {
                updateConnection(gesture, at: location)
            } else if marquee != nil {
                updateMarquee(gesture, at: location)
            }
        }

        // MARK: Clicks

        /// Click selects; ⇧click adds/removes; click on empty canvas deselects (DESIGN §5).
        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            containerView.becomeFirstResponder()
            let point = gesture.location(in: containerView.canvasArea)
            let additive = gesture.modifierFlags.contains(.shift)
            switch renderer.hitTest(point) {
            case let .node(slug), let .inputPort(slug), let .outputPort(slug, _):
                if inlineEditor?.slug != slug {
                    commitInlineEditor()
                }
                if additive {
                    select(selection.symmetricDifference([slug]))
                } else if !selection.contains(slug) || selection.count > 1 {
                    select([slug])
                }
            case .edge, .none:
                commitInlineEditor()
                if !additive {
                    select([])
                }
            }
        }

        /// Double-click a node name → inline rename; empty canvas → the Add Action palette there (DESIGN §5).
        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: containerView.canvasArea)
            switch renderer.hitTest(point) {
            case let .node(slug):
                if let frame = renderer.nodeFrame(slug),
                   canvasPoint(point).y < frame.minY + CanvasGeometry.nodeMinHeight
                {
                    beginRename(slug)
                } else {
                    beginNoteEditing(slug)
                }
            case .none:
                host.presentPalette(at: canvasPoint(point), connectingFrom: nil)
            case .edge, .inputPort, .outputPort:
                break
            }
        }

        // MARK: Hover

        /// Hover: hairline ring and revealed `error` port on nodes, 1.3× ports, accent edges (DESIGN §3–§4).
        @objc func handleHover(_ gesture: UIHoverGestureRecognizer) {
            guard nodeDrag == nil, connectionDrag == nil, marquee == nil else { return }
            switch gesture.state {
            case .began, .changed:
                let point = gesture.location(in: containerView.canvasArea)
                lastPointer = point
                setHover(renderer.hitTest(point))
            default:
                lastPointer = nil
                setHover(.none)
            }
        }

        func setHover(_ hit: CanvasHit) {
            guard hit != hoverHit else { return }
            hoverHit = hit
            switch hit {
            case let .node(slug):
                renderer.setHovered(slug)
                renderer.setPortEmphasis([:])
                renderer.setEdgeHighlight(.hovered, on: nil)
            case let .inputPort(slug):
                renderer.setHovered(slug)
                renderer.setPortEmphasis([slug: [.input: .active]])
                renderer.setEdgeHighlight(.hovered, on: nil)
            case let .outputPort(slug, port):
                renderer.setHovered(slug)
                renderer.setPortEmphasis([slug: [.output(port): .active]])
                renderer.setEdgeHighlight(.hovered, on: nil)
            case let .edge(edge):
                renderer.setHovered(nil)
                renderer.setPortEmphasis([:])
                renderer.setEdgeHighlight(.hovered, on: edge)
            case .none:
                renderer.setHovered(nil)
                renderer.setPortEmphasis([:])
                renderer.setEdgeHighlight(.hovered, on: nil)
            }
        }

        // MARK: Tray drop (UIDropInteractionDelegate)

        public func dropInteraction(_: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
            session.localDragSession?.items.contains { $0.localObject is CanvasTrayDragPayload } ?? false
        }

        public func dropInteraction(_: UIDropInteraction, sessionDidUpdate _: any UIDropSession) -> UIDropProposal {
            UIDropProposal(operation: .copy)
        }

        /// A tray item dropped on the canvas is added at the cursor (DESIGN §5 "Add").
        public func dropInteraction(_: UIDropInteraction, performDrop session: any UIDropSession) {
            let point = session.location(in: containerView.canvasArea)
            for item in session.items {
                if let payload = item.localObject as? CanvasTrayDragPayload {
                    host.addAction(payload.type, at: canvasPoint(point), connectingFrom: nil)
                }
            }
        }
    }
#endif
