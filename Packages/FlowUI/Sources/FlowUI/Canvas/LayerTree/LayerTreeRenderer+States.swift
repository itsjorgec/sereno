// LayerTreeRenderer+States — node states (DESIGN §3), port emphasis and edge highlights (§5), run styling
// (§9, D-23), and the viewport side: text re-rasterisation and level-of-detail (ADR 0015).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    extension LayerTreeRenderer {
        // MARK: Node states

        /// The full look of one node: interaction, selection and run style merged.
        func visualState(for slug: Slug) -> NodeVisualState {
            let current = interaction[slug] ?? NodeInteraction()
            var state = NodeVisualState()
            state.hovered = current.hovered
            state.dragging = current.dragging
            state.dropTarget = current.dropTarget
            state.selected = selection.contains(slug)
            state.errorPortRevealed = current.hovered || state.selected
            if runOverlay != nil {
                let run = CanvasRunStyle.node(slug, in: runOverlay)
                state.onPath = run.isOnPath
                state.dimmed = run.isDimmed
                state.durationText = run.durationText
                state.pulses = run.pulses
            }
            return state
        }

        func refreshStates(_ slugs: some Sequence<Slug>) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for slug in slugs {
                if let position = nodePositions[slug] {
                    nodeLayers[position].setState(visualState(for: slug), style: style)
                }
            }
            CATransaction.commit()
        }

        private func setInteraction(_ slugs: Set<Slug>, _ keyPath: WritableKeyPath<NodeInteraction, Bool>) {
            var changed: Set<Slug> = []
            for (slug, value) in interaction where value[keyPath: keyPath] && !slugs.contains(slug) {
                interaction[slug]?[keyPath: keyPath] = false
                if interaction[slug]?.isEmpty ?? false {
                    interaction[slug] = nil
                }
                changed.insert(slug)
            }
            for slug in slugs where !(interaction[slug]?[keyPath: keyPath] ?? false) {
                interaction[slug, default: NodeInteraction()][keyPath: keyPath] = true
                changed.insert(slug)
            }
            if !changed.isEmpty {
                refreshStates(changed)
            }
        }

        /// Hairline `borderStrong` ring and the revealed `error` port (DESIGN §3).
        public func setHovered(_ slug: Slug?) {
            setInteraction(slug.map { [$0] } ?? [], \.hovered)
        }

        /// `shadow.drag` + the selection ring on the dragged nodes.
        public func setDragging(_ slugs: Set<Slug>) {
            setInteraction(slugs, \.dragging)
        }

        /// Accent ring + 6 pt `accentSoft` halo on the node a connection would land on.
        public func setDropTarget(_ slug: Slug?) {
            setInteraction(slug.map { [$0] } ?? [], \.dropTarget)
        }

        /// Port emphasis per node; nodes missing from `emphasis` return to normal (DESIGN §3, §5).
        func setPortEmphasis(_ emphasis: [Slug: [CanvasPortKey: PortEmphasis]]) {
            let touched = Set(emphasizedPorts.keys).union(emphasis.keys)
            emphasizedPorts = emphasis
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for slug in touched {
                if let position = nodePositions[slug] {
                    nodeLayers[position].setPortEmphasis(emphasis[slug] ?? [:], style: style)
                }
            }
            CATransaction.commit()
        }

        /// Hover (`accent`) and splice-target (`accent`, 4 pt) edges (DESIGN §4, §5).
        func setEdgeHighlight(_ highlight: EdgeHighlight, on edge: Edge?) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edgeSet.setHighlight(highlight, on: edge)
            CATransaction.commit()
        }

        /// The selected edge (`nil` deselects); re-applied after scene changes so a re-added edge keeps it.
        func setSelectedEdge(_ edge: Edge?) {
            selectedEdge = edge
            setEdgeHighlight(.selected, on: edge)
        }

        // MARK: Run overlay

        /// Applies a run overlay's node and edge styles (D-23); `nil` restores normal styling. Badge and footer
        /// changes arrive through `apply(scene:)` (`CanvasScene(flow:overlay:)`).
        public func apply(runOverlay overlay: CanvasRunOverlay?) {
            guard overlay != runOverlay else { return }
            let previous = runOverlay
            runOverlay = overlay
            let touched: [Slug] = if previous == nil, overlay == nil {
                []
            } else {
                nodes.map(\.slug)
            }
            refreshStates(touched)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edgeSet.setRunStyles(runEdgeStyles())
            CATransaction.commit()
        }

        func runEdgeStyles() -> [Edge: CanvasEdgeRunStyle] {
            guard let runOverlay else { return [:] }
            var styles: [Edge: CanvasEdgeRunStyle] = [:]
            for edge in runOverlay.edges.keys where edgeSet.positions[edge] != nil {
                styles[edge] = CanvasRunStyle.edge(edge, in: runOverlay)
            }
            return styles
        }

        // MARK: Viewport

        func applyViewport(previous: CanvasViewport) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvasLayer.setAffineTransform(viewport.transform)
            CATransaction.commit()
            let wanted = CanvasLevelOfDetail.isDetailed(scale: viewport.scale, threshold: options.levelOfDetailZoom)
            if !detailInitialized {
                detailTarget = wanted
                initializeDetailIfNeeded()
            } else if wanted != detailTarget {
                detailTarget = wanted
                scheduleDetailPass()
            }
            if viewport.scale != previous.scale {
                scheduleRescale()
            }
        }

        /// The level-of-detail threshold (`CanvasOptions.levelOfDetailZoom`).
        public var levelOfDetailZoom: CGFloat {
            get { options.levelOfDetailZoom }
            set {
                guard newValue != options.levelOfDetailZoom else { return }
                options.levelOfDetailZoom = newValue
                let wanted = CanvasLevelOfDetail.isDetailed(scale: viewport.scale, threshold: newValue)
                if !detailInitialized {
                    detailTarget = wanted
                } else if wanted != detailTarget {
                    detailTarget = wanted
                    scheduleDetailPass()
                }
            }
        }

        /// Whether nodes currently draw text (the target of the running level-of-detail pass).
        public var isDetailed: Bool {
            detailTarget
        }

        /// First viewport or first layout, whichever comes first (first paint): every node gets its detail
        /// state synchronously, so a Flow opened below the threshold never creates text bitmaps.
        func initializeDetailIfNeeded() {
            guard !detailInitialized else { return }
            detailInitialized = true
            detailTarget = CanvasLevelOfDetail.isDetailed(scale: viewport.scale, threshold: options.levelOfDetailZoom)
            detailTask?.cancel()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in nodeLayers {
                layer.setDetailed(detailTarget)
            }
            CATransaction.commit()
        }

        /// Switches nodes in or out of level-of-detail once per threshold crossing, visible nodes first, in
        /// frame-sized chunks like the text rescale pass (ADR 0015).
        private func scheduleDetailPass() {
            detailTask?.cancel()
            let target = detailTarget
            let visible = currentHitIndex().ids(intersecting: viewport.visibleCanvasRect(in: view.bounds))
            let order = CanvasLevelOfDetail.passOrder(count: nodeLayers.count, visible: visible)
                .filter { nodeLayers[$0].isDetailed != target }
            let chunks = CanvasLevelOfDetail.chunks(order, size: options.rescaleChunk)
            detailTask = Task { [weak self] in
                for chunk in chunks {
                    guard let self, !Task.isCancelled else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    for position in chunk where position < nodeLayers.count {
                        self.nodeLayers[position].setDetailed(target)
                    }
                    CATransaction.commit()
                    try? await Task.sleep(for: .milliseconds(8))
                }
            }
        }

        /// Re-rasterises text once the zoom has been still for `rescaleDelay` (not per frame), visible nodes
        /// first, `rescaleChunk` nodes per frame so the pass never blocks the main thread for a whole frame.
        private func scheduleRescale() {
            guard options.rescaleTextOnZoomEnd else { return }
            rescaleTask?.cancel()
            let delay = options.rescaleDelay
            rescaleTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                await self?.rescaleProgressively()
            }
        }

        private func rescaleProgressively() async {
            let target = targetTextScale
            textScale = target
            let visible = currentHitIndex().ids(intersecting: viewport.visibleCanvasRect(in: view.bounds))
            let pending = CanvasLevelOfDetail.passOrder(count: nodeLayers.count, visible: visible)
                .filter { nodeLayers[$0].pendingTextScale != target }
            // Hidden text only records the scale (cheap); it is applied when the node shows text again.
            let chunkSize = detailTarget ? options.rescaleChunk : max(pending.count, 1)
            for chunk in CanvasLevelOfDetail.chunks(pending, size: chunkSize) {
                guard !Task.isCancelled else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for position in chunk where position < nodeLayers.count {
                    nodeLayers[position].setTextScale(target)
                }
                CATransaction.commit()
                try? await Task.sleep(for: .milliseconds(8))
            }
        }

        var screenScale: CGFloat {
            let scale = view.traitCollection.displayScale
            return scale > 0 ? scale : 2
        }

        /// Backing scale for text at the current zoom.
        var targetTextScale: CGFloat {
            let zoom = options.rescaleTextOnZoomEnd ? viewport.scale : 1
            let raw = screenScale * min(zoom, CanvasGeometry.zoomMax)
            return max((raw * 4).rounded(.up) / 4, options.minimumTextScale)
        }

        /// Sets text `contentsScale` on every node at once — first paint and display changes only; zooms go
        /// through `rescaleProgressively()`. Returns whether anything changed.
        @discardableResult
        func applyTextScale(force: Bool) -> Bool {
            let target = targetTextScale
            guard force || target != textScale else { return false }
            textScale = target
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in nodeLayers {
                layer.setTextScale(target)
            }
            CATransaction.commit()
            return true
        }
    }
#endif
