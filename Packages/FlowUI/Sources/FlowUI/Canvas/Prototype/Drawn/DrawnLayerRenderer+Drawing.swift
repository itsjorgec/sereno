// DrawnLayerRenderer+Drawing — the per-frame `draw(_:)` of ADR 0015 option B: background, dot grid, batched
// edges, culled nodes (DESIGN §3–§4, PRD §11.11).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    extension DrawnLayerRenderer {
        /// Draws `dirtyRect` (drawn-view points) of the canvas. Called by `DrawnCanvasView.draw(_:)`.
        func drawContent(in ctx: CGContext, dirtyRect: CGRect) {
            let start = CACurrentMediaTime()
            ctx.setFillColor(painter.palette.surfaceSunken)
            ctx.fill(dirtyRect)
            drawGrid(in: ctx, dirtyRect: dirtyRect)
            let transform = contentTransform
            let visible = dirtyRect.applying(transform.inverted())
            ctx.saveGState()
            ctx.concatenate(transform)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            stats.visibleEdges = drawEdges(in: ctx, visible: visible)
            let nodes = graph.nodeIndex.ids(intersecting: visible.insetBy(
                dx: -DrawnMetrics.shadowOutset, dy: -DrawnMetrics.labelOutset
            ))
            stats.visibleNodes = nodes.count
            if options.nodeBitmapCache {
                stats.rasterizedNodes = drawCachedNodes(nodes, in: ctx, start: start)
            } else {
                let style = paintStyle
                for id in nodes {
                    paintVector(id, style: style, in: ctx)
                }
            }
            ctx.restoreGState()
            stats.lastDrawMs = (CACurrentMediaTime() - start) * 1000
            stats.draws += 1
            drawObserver?(stats)
        }

        /// Style for painting straight into the drawn view's UIKit context.
        var paintStyle: DrawnPaintStyle {
            DrawnPaintStyle(
                shadow: options.shadow,
                pixelsPerPoint: pixelsPerPoint,
                shadowOffsetScale: drawnViewport.scale,
                shadowBlurScale: drawnViewport.scale,
                greekBelowPixels: options.greekBelowPixels
            )
        }

        // MARK: Edges (DESIGN §4)

        /// Strokes every visible cached edge path, batched or per edge (`DrawnEdgeStroke`). Returns how many
        /// edges met the visible rect.
        private func drawEdges(in ctx: CGContext, visible: CGRect) -> Int {
            let ids = graph.edgeIndex.ids(intersecting: visible)
            let palette = painter.palette
            ctx.setLineWidth(CanvasGeometry.edgeWidth)
            ctx.setLineCap(.round)
            let batched = switch options.edgeStroke {
            case .batched: true
            case .perEdge: false
            case .auto: drawnViewport.scale < options.batchBelowScale
            }
            guard batched else {
                for id in ids {
                    ctx.setStrokeColor(graph.isErrorEdge[id] ? palette.danger : palette.edge)
                    for segment in graph.segments[id] where segment.bounds.intersects(visible) {
                        ctx.addPath(segment.path)
                    }
                    ctx.strokePath()
                }
                return ids.count
            }
            var errorEdges: [Int] = []
            for id in ids {
                if graph.isErrorEdge[id] {
                    errorEdges.append(id)
                } else {
                    ctx.addPath(graph.paths[id])
                }
            }
            ctx.setStrokeColor(palette.edge)
            ctx.strokePath()
            for id in errorEdges {
                ctx.addPath(graph.paths[id])
            }
            ctx.setStrokeColor(palette.danger)
            ctx.strokePath()
            return ids.count
        }

        // MARK: Nodes (DESIGN §3)

        private func paintVector(_ id: Int, style: DrawnPaintStyle, in ctx: CGContext) {
            let node = graph.nodes[id]
            painter.paint(node, state: nodeState(id), at: node.frame.origin, style: style, in: ctx)
        }

        private func nodeState(_ id: Int) -> DrawnNodeState {
            DrawnNodeState(index: id, selected: selection.contains(id), ports: graph.ports[id])
        }

        /// Bitmap-cache mode: blits each node's image, rasterising missing or stale ones within the per-frame
        /// budget; past it, stale images are blitted scaled and missing ones drawn as vectors, and another frame
        /// is scheduled. Returns how many nodes were rasterised.
        private func drawCachedNodes(_ ids: [Int], in ctx: CGContext, start: CFTimeInterval) -> Int {
            let bucket = rasterBucket ?? DrawnBitmapCache.bucket(forPixelsPerPoint: pixelsPerPoint)
            rasterBucket = bucket
            let deadline = start + options.rasterBudgetMs / 1000
            let style = paintStyle
            var rasterized = 0
            var deferred = false
            for id in ids {
                let node = graph.nodes[id]
                var entry = bitmaps.entry(id)
                if entry?.bucket != bucket {
                    if CACurrentMediaTime() < deadline {
                        entry = bitmaps.rasterize(
                            node, state: nodeState(id), bucket: bucket, painter: painter, style: style
                        ) ?? entry
                        rasterized += 1
                    } else {
                        deferred = true
                    }
                }
                if let entry {
                    DrawnNodePainter.drawImage(entry.image, in: DrawnMetrics.visualBounds(of: node.frame), ctx: ctx)
                } else {
                    paintVector(id, style: style, in: ctx)
                }
            }
            if deferred {
                scheduleFollowUpFrame()
            }
            return rasterized
        }

        private func scheduleFollowUpFrame() {
            guard !followUpScheduled else { return }
            followUpScheduled = true
            Task { [weak self] in
                guard let self else { return }
                followUpScheduled = false
                canvasView.setNeedsDisplay()
            }
        }

        // MARK: Grid (DESIGN §2.2 `grid.dot`)

        /// Fills one 2 pt square per visible grid point (canvas multiples of 24 pt) in a single `fill(_:)`.
        /// Skipped when the on-screen pitch drops below `gridMinPitch` (the dots would merge into a tint).
        /// A tiled pre-rendered dot image (`draw(_:in:byTiling:)`) measured slower.
        private func drawGrid(in ctx: CGContext, dirtyRect: CGRect) {
            let pitch = CanvasGeometry.gridDotPitch * drawnViewport.scale
            guard pitch >= options.gridMinPitch else { return }
            let originX = drawnViewport.offset.x + overscan
            let originY = drawnViewport.offset.y + overscan
            let firstX = originX + ((dirtyRect.minX - originX) / pitch).rounded(.down) * pitch
            var y = originY + ((dirtyRect.minY - originY) / pitch).rounded(.down) * pitch
            var rects: [CGRect] = []
            while y <= dirtyRect.maxY + 1 {
                var x = firstX
                while x <= dirtyRect.maxX + 1 {
                    rects.append(CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    x += pitch
                }
                y += pitch
            }
            ctx.setFillColor(painter.palette.gridDot)
            ctx.fill(rects)
        }
    }
#endif
