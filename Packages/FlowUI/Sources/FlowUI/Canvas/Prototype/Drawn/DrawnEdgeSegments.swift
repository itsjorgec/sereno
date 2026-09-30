// DrawnEdgeSegments — each edge's cubic (DESIGN §4) cut into short pieces with their own bounds, so a frame of
// the drawn renderer (ADR 0015 option B) hands Core Graphics only the part of a long edge that is on screen.
// Clipping does not help: CG processes a stroke's full geometry before the clip discards it, so a 3000 px edge
// with 200 px on screen costs 3000 px. Batching the pieces into one stroke is worse (every piece's crossings
// become scan-conversion events), so they are stroked per edge.

#if canImport(UIKit)
    import CoreGraphics

    /// One piece of an edge's bezier and the canvas rect its 2 pt stroke can touch.
    struct DrawnEdgeSegment {
        let path: CGPath
        let bounds: CGRect
    }

    enum DrawnEdgeSegments {
        /// Target length of one piece, in canvas points (measured along the control polygon).
        static let pieceLength: CGFloat = 96

        /// Splits `edge` into ⌈length / pieceLength⌉ sub-curves (de Casteljau at even `t`).
        static func make(_ edge: CanvasEdge) -> [DrawnEdgeSegment] {
            let points = [edge.start, edge.control1, edge.control2, edge.end]
            let polygon = zip(points, points.dropFirst()).reduce(CGFloat(0)) { $0 + hypot(
                $1.1.x - $1.0.x,
                $1.1.y - $1.0.y
            ) }
            let count = max(Int((polygon / pieceLength).rounded(.up)), 1)
            var segments: [DrawnEdgeSegment] = []
            segments.reserveCapacity(count)
            for index in 0 ..< count {
                let piece = subcurve(
                    points,
                    from: CGFloat(index) / CGFloat(count),
                    to: CGFloat(index + 1) / CGFloat(count)
                )
                let path = CGMutablePath()
                path.move(to: piece[0])
                path.addCurve(to: piece[3], control1: piece[1], control2: piece[2])
                let pad = CanvasGeometry.edgeWidth
                segments.append(DrawnEdgeSegment(path: path, bounds: bounds(of: piece).insetBy(dx: -pad, dy: -pad)))
            }
            return segments
        }

        /// The control points of the part of cubic `curve` between `t0` and `t1`.
        private static func subcurve(_ curve: [CGPoint], from t0: CGFloat, to t1: CGFloat) -> [CGPoint] {
            let tail = split(curve, at: t0).1
            guard t0 < 1 else { return tail }
            return split(tail, at: (t1 - t0) / (1 - t0)).0
        }

        private static func split(_ curve: [CGPoint], at fraction: CGFloat) -> ([CGPoint], [CGPoint]) {
            func lerp(_ from: CGPoint, _ to: CGPoint) -> CGPoint {
                CGPoint(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction)
            }
            let ab = lerp(curve[0], curve[1]), bc = lerp(curve[1], curve[2]), cd = lerp(curve[2], curve[3])
            let abc = lerp(ab, bc), bcd = lerp(bc, cd)
            let mid = lerp(abc, bcd)
            return ([curve[0], ab, abc, mid], [mid, bcd, cd, curve[3]])
        }

        private static func bounds(of points: [CGPoint]) -> CGRect {
            let xs = points.map(\.x), ys = points.map(\.y)
            let minX = xs.min() ?? 0, minY = ys.min() ?? 0
            return CGRect(x: minX, y: minY, width: (xs.max() ?? 0) - minX, height: (ys.max() ?? 0) - minY)
        }
    }
#endif
