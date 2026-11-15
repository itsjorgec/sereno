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
            drag.delaysTouchesBegan = false
            area.addGestureRecognizer(drag)
            pointerDragRecognizer = drag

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

        /// The touch-down point of a pointer drag, before the recognizer's slop moves `location(in:)`; the
        /// click also takes keyboard focus so space+drag works right away.
        public func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gesture === pointerDragRecognizer {
                pointerDown = touch.location(in: containerView.canvasArea)
                containerView.claimKeyboardFocus()
            }
            return true
        }

        // MARK: Pan and zoom

        /// Plain wheel / two-finger scroll pans; ⌘+wheel zooms around the cursor (DESIGN §5).
        @objc func handleScroll(_ gesture: UIPanGestureRecognizer) {
            let area = containerView.canvasArea
            let translation = gesture.translation(in: area)
            gesture.setTranslation(.zero, in: area)
            if translation != .zero {
                userMovedViewport()
            }
            if gesture.modifierFlags.contains(.command) {
                let factor = CanvasZoom.wheelZoomFactor(deltaY: translation.y)
                applyViewport(renderer.viewport.zoomed(by: factor, around: gesture.location(in: area)))
            } else {
                applyViewport(renderer.viewport.panned(by: translation))
            }
            if gesture.state == .ended || gesture.state == .cancelled {
                scheduleViewportNotification(immediately: true)
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            // `scale` is reset after each event, so it is the increment since the last one (not cumulative).
            let factor = CanvasZoom.pinchZoomFactor(scale: gesture.scale)
            gesture.scale = 1
            if factor != 1 {
                userMovedViewport()
            }
            applyViewport(renderer.viewport.zoomed(by: factor, around: gesture.location(in: containerView.canvasArea)))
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
                userMovedViewport()
                fallthrough
            case .changed:
                if let panStart {
                    applyViewport(panStart.panned(by: translation))
                }
            default:
                panStart = nil
                containerView.setGrabbing(false)
                scheduleViewportNotification(immediately: true)
            }
        }

        // MARK: Primary-button drag

        /// Decides at `.began` what a pointer drag is, from the touch-down point (`pointerDown`) rather than
        /// the post-slop location (DESIGN §5, `CanvasDragIntent`): middle button or space held → pan; output
        /// port → connect (⌥ → palette); node → move the selection; anything else → marquee.
        @objc func handlePointerDrag(_ gesture: UIPanGestureRecognizer) {
            let area = containerView.canvasArea
            if gesture.state == .began {
                beginPointerDrag(gesture)
            }
            let location = gesture.location(in: area)
            lastPointer = location
            containerView.pointerMoved(to: location)
            if panStart != nil {
                handlePan(gesture)
                return
            }
            if nodeDrag != nil {
                updateNodeDrag(gesture, at: location)
            } else if connectionDrag != nil {
                updateConnection(gesture, at: location)
            } else if marquee != nil {
                updateMarquee(gesture, at: location)
            }
        }

        private func beginPointerDrag(_ gesture: UIPanGestureRecognizer) {
            let area = containerView.canvasArea
            let location = gesture.location(in: area)
            let translation = gesture.translation(in: area)
            let start = pointerDown ?? CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            pointerDown = nil
            commitInlineEditor()
            let shift = gesture.modifierFlags.contains(.shift)
            let hit = renderer.hitTest(start)
            let intent = CanvasDragIntent.decide(
                start: Self.dragStart(hit),
                spaceDown: containerView.isSpaceDown,
                middleButton: gesture.buttonMask.contains(.button(3)),
                shift: shift
            )
            switch (intent, hit) {
            case (.pan, _):
                panStart = renderer.viewport
                containerView.setGrabbing(containerView.isSpaceDown)
            case let (.connect, .outputPort(slug, port)):
                beginConnection(from: CanvasPortRef(slug: slug, port: port), at: start, gesture: gesture)
            case let (.moveNode, .node(slug)):
                beginNodeDrag(slug, at: start)
            case (.marquee, _):
                beginMarquee(at: start, additive: shift)
            default:
                break
            }
        }

        static func dragStart(_ hit: CanvasHit) -> CanvasDragIntent.Start {
            switch hit {
            case .outputPort: .outputPort
            case .inputPort: .inputPort
            case .node: .node
            case .edge, .none: .empty
            }
        }

        // MARK: Clicks

        /// Click selects; ⇧click adds/removes; a click on an edge's 14 pt hit path selects the edge; click on
        /// empty canvas deselects (DESIGN §4, §5; `CanvasSelectionRules.click`).
        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            containerView.becomeFirstResponder()
            let point = gesture.location(in: containerView.canvasArea)
            let target = Self.clickTarget(renderer.hitTest(point))
            if case let .node(slug) = target, inlineEditor?.slug == slug {
                // Keep the inline editor of the clicked node open.
            } else {
                commitInlineEditor()
            }
            let outcome = CanvasSelectionRules.click(
                target,
                additive: gesture.modifierFlags.contains(.shift),
                selection: selection,
                selectedEdge: selectedEdge
            )
            switch outcome {
            case let .selectNodes(slugs): select(slugs)
            case let .selectEdge(edge): selectEdge(edge)
            case .clear: deselectAll()
            case .keep: break
            }
        }

        static func clickTarget(_ hit: CanvasHit) -> CanvasClickTarget {
            switch hit {
            case let .node(slug), let .inputPort(slug), let .outputPort(slug, _): .node(slug)
            case let .edge(edge): .edge(edge)
            case .none: .empty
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
                containerView.pointerMoved(to: point)
                if gesture.state == .began {
                    containerView.claimKeyboardFocus()
                }
                setHover(renderer.hitTest(point))
            default:
                lastPointer = nil
                containerView.pointerMoved(to: nil)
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
